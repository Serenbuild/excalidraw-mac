import AppKit

/// One drawing (.excalidraw file) per window.
///
/// The live scene lives in the web editor. Saving asks the editor for its
/// serialized JSON first and then lets NSDocument write it, so we inherit
/// everything native: autosave, versions, rename/move, recent files, the
/// "edited" dot and save prompts on close and quit.
@objc(ExcalidrawDocument)
final class ExcalidrawDocument: NSDocument {
    /// Contents last read from or written to disk; what a fresh editor shows.
    private(set) var content: String?

    /// Bumped on every edit reported by the editor.
    private var editSequence = 0
    /// Data handed to NSDocument's writing machinery for the current save.
    private var pendingWrite: Data?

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
        // Revert: the editor is already showing something else.
        editor?.loadContent(text)
    }

    // MARK: Writing

    func noteEdited() {
        editSequence += 1
        updateChangeCount(.changeDone)
    }

    override func save(
        to url: URL,
        ofType typeName: String,
        for saveOperation: NSDocument.SaveOperationType,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let editor, editor.isReady else {
            // Editor not running (yet): write what we last loaded.
            pendingWrite = Data((content ?? Self.emptyScene).utf8)
            writeToDisk(url, typeName, saveOperation) { [weak self] error in
                self?.pendingWrite = nil
                completionHandler(error)
            }
            return
        }

        let sequenceAtSnapshot = editSequence
        editor.serialize { result in
            switch result {
            case .failure(let error):
                logError("serialize failed: \(error.localizedDescription)")
                completionHandler(error)
            case .success(let json):
                self.pendingWrite = Data(json.utf8)
                self.writeToDisk(url, typeName, saveOperation) { error in
                    self.pendingWrite = nil
                    if error == nil {
                        self.content = json
                        // Edits made while we were serializing are not on disk yet.
                        if self.editSequence != sequenceAtSnapshot {
                            self.updateChangeCount(.changeDone)
                        }
                    }
                    completionHandler(error)
                }
            }
        }
    }

    /// NSDocument's own save (writes `pendingWrite` via `data(ofType:)`).
    private func writeToDisk(
        _ url: URL,
        _ typeName: String,
        _ saveOperation: NSDocument.SaveOperationType,
        _ completionHandler: @escaping (Error?) -> Void
    ) {
        super.save(to: url, ofType: typeName, for: saveOperation, completionHandler: completionHandler)
    }

    override func data(ofType typeName: String) throws -> Data {
        guard let pendingWrite else {
            throw AppError.make("Nothing to save", code: NSFileWriteUnknownError)
        }
        return pendingWrite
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
