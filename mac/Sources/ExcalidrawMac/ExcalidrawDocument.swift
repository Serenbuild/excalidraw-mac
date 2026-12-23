import AppKit

/// One drawing (.excalidraw file) per window.
///
/// The live scene lives in the web editor. Saving asks the editor for its
/// serialized JSON first and then lets NSDocument write it, so we inherit
/// everything native: autosave, versions, rename/move, recent files, the
/// "edited" dot and save prompts on close and quit.
///
/// The order matters. NSDocument holds a lock for the whole of a save, and
/// edits (`updateChangeCount`), ⌘S and closing wait for that lock on the main
/// thread. The editor's answer also arrives on the main thread, so asking the
/// editor from inside the save (`save(to:…)`) can deadlock the app for good,
/// which happened whenever an AI agent drew while an autosave ran. So we ask
/// the editor *before* NSDocument's save starts (`refreshSnapshot`), and
/// `save(to:…)` / `data(ofType:)` only use what we already have.
@objc(ExcalidrawDocument)
final class ExcalidrawDocument: NSDocument {
    /// Contents last read from or written to disk; what a fresh editor shows.
    private(set) var content: String?

    /// Bumped on every edit reported by the editor, and on every read, so a
    /// snapshot taken before a revert is never written afterwards.
    private var editSequence = 0
    /// `editSequence` that `content` reflects.
    private var contentSequence = 0
    /// Latest scene serialized by the editor, and the `editSequence` it reflects.
    private var snapshot: (json: String, sequence: Int)?
    /// Callers waiting for the editor's scene, with the edit each one needs.
    private var snapshotWaiters: [(sequence: Int, done: () -> Void)] = []
    /// A request to the editor is in flight (one at a time).
    private var isRefreshing = false
    /// What the save in progress is writing (set in `data(ofType:)`).
    private var writing: (json: String, sequence: Int)?

    /// Longest we wait for the editor before saving what we already have.
    static var serializeTimeout: TimeInterval = 10

    override var fileURL: URL? {
        didSet { editor?.updateName() }
    }

    var editor: EditorWindowController? {
        windowControllers.first as? EditorWindowController
    }

    /// A blank window nobody has touched (replaced when a file is opened).
    var isPristine: Bool {
        fileURL == nil && !isDocumentEdited && editSequence == 0 && content == nil
    }

    /// The newest scene known without asking the editor, nil for a new
    /// drawing: what a (re)loaded editor should show.
    var latestContents: String? {
        if let snapshot, snapshot.sequence >= contentSequence { return snapshot.json }
        return content
    }

    private var latest: (json: String, sequence: Int) {
        if let snapshot, snapshot.sequence >= contentSequence { return snapshot }
        return (content ?? Self.emptyScene, contentSequence)
    }

    override class var autosavesInPlace: Bool { true }

    override class var readableTypes: [String] { [FileTypes.scene, FileTypes.library] }
    override class var writableTypes: [String] { [FileTypes.scene] }
    override class func isNativeType(_ type: String) -> Bool { type == FileTypes.scene }

    override func makeWindowControllers() {
        addWindowController(EditorWindowController())
    }

    // MARK: Reading

    override func read(from data: Data, ofType typeName: String) throws {
        guard let text = String(data: data, encoding: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String == "excalidraw"
        else {
            throw AppError.make(L10n.s(
                "This file is not a valid Excalidraw drawing.",
                "这个文件不是有效的 Excalidraw 绘图。",
                "這個檔案不是有效的 Excalidraw 繪圖。"
            ))
        }
        content = text
        editSequence += 1
        contentSequence = editSequence
        snapshot = nil
        // Revert: the editor is already showing something else.
        editor?.loadContent(text)
    }

    // MARK: Editing

    func noteEdited() {
        editSequence += 1
        updateChangeCount(.changeDone)
    }

    // MARK: Saving: entry points (ask the editor first, then let NSDocument save)

    override func save(_ sender: Any?) {
        refreshSnapshot { super.save(sender) }
    }

    override func saveAs(_ sender: Any?) {
        refreshSnapshot { super.saveAs(sender) }
    }

    override func saveTo(_ sender: Any?) {
        refreshSnapshot { super.saveTo(sender) }
    }

    override func autosave(
        withImplicitCancellability autosavingIsImplicitlyCancellable: Bool,
        completionHandler: @escaping (Error?) -> Void
    ) {
        refreshSnapshot {
            super.autosave(
                withImplicitCancellability: autosavingIsImplicitlyCancellable,
                completionHandler: completionHandler
            )
        }
    }

    /// Saves what the editor shows right now (for AI agents and tests, which
    /// call `save(to:…)` directly rather than going through a menu action).
    func saveWithLatestContents(
        to url: URL,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        refreshSnapshot {
            self.save(to: url, ofType: FileTypes.scene, for: saveOperation, completionHandler: completionHandler)
        }
    }

    /// Asks the editor for its current scene, then runs `done`. Never runs
    /// inside NSDocument's save lock; always calls `done` (after a timeout at
    /// the latest), so a stuck editor cannot hold up saving or quitting.
    private func refreshSnapshot(_ done: @escaping () -> Void) {
        snapshotWaiters.append((editSequence, done))
        requestSnapshot()
    }

    /// Asks the editor once for everyone waiting. Callers whose edits came
    /// after the request in flight started wait for the next request.
    private func requestSnapshot() {
        guard !isRefreshing, !snapshotWaiters.isEmpty else { return }
        guard let editor, editor.isReady else { return releaseWaiters(upTo: .max) }

        isRefreshing = true
        let sequence = editSequence
        var finished = false
        let finish = { (json: String?) in
            guard !finished else { return }
            finished = true
            self.isRefreshing = false
            // Ignore answers that are older than what we have (or than a revert).
            if let json, sequence >= self.latest.sequence {
                self.snapshot = (json, sequence)
            }
            // Without an answer, save what we have rather than ask again and again.
            self.releaseWaiters(upTo: json == nil ? .max : sequence)
            self.requestSnapshot()
        }
        editor.serialize { result in
            switch result {
            case .success(let json): finish(json)
            case .failure(let error):
                logError("serialize failed, saving the last known contents: \(error.localizedDescription)")
                finish(nil)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.serializeTimeout) {
            if !finished { logError("serialize timed out, saving the last known contents") }
            finish(nil)
        }
    }

    private func releaseWaiters(upTo sequence: Int) {
        let ready = snapshotWaiters.filter { $0.sequence <= sequence }
        snapshotWaiters.removeAll { $0.sequence <= sequence }
        ready.forEach { $0.done() }
    }

    // MARK: Saving: NSDocument's machinery (runs under its lock: never wait here)

    override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        super.save(to: url, ofType: typeName, for: saveOperation) { error in
            let written = self.writing
            self.writing = nil
            if error == nil, let written {
                if written.sequence >= self.contentSequence {
                    self.content = written.json
                    self.contentSequence = written.sequence
                }
                // Edits made after the snapshot are not on disk yet. Mark them
                // once NSDocument has finished updating its own change count.
                if written.sequence != self.editSequence {
                    DispatchQueue.main.async { self.updateChangeCount(.changeDone) }
                }
            }
            completionHandler(error)
        }
    }

    override func data(ofType typeName: String) throws -> Data {
        let latest = self.latest
        writing = latest
        return Data(latest.json.utf8)
    }

    // MARK: Naming

    /// Name used for exported images, e.g. "Diagram" for "Diagram.excalidraw".
    var exportName: String {
        fileURL?.deletingPathExtension().lastPathComponent ?? displayName
    }

    private static let emptyScene = """
    {"type":"excalidraw","version":2,"source":"excalidraw-mac","elements":[],"appState":{},"files":{}}
    """
}
