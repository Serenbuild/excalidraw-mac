#if DEBUG
import AppKit
import WebKit

/// End-to-end checks that drive the real app with real key and mouse events.
/// Debug builds only:
///
///   EXCALIDRAW_SELFTEST=1 EXCALIDRAW_DATA_DIR=/tmp/x dist/debug/Excalidraw.app/Contents/MacOS/Excalidraw
@MainActor
enum SelfTest {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["EXCALIDRAW_SELFTEST"] != nil }

    private static var failures = 0
    private static let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("excalidraw-selftest-\(getpid())", isDirectory: true)

    static func start() {
        Task { @MainActor in
            do {
                try await runAll()
            } catch {
                check(false, "unexpected error: \(error)")
            }
            NSDocumentController.shared.clearRecentDocuments(nil)
            print(failures == 0 ? "SELFTEST OK" : "SELFTEST FAILED (\(failures))")
            fflush(stdout)
            exit(failures == 0 ? 0 : 1)
        }
    }

    // MARK: Scenarios

    private static func runAll() async throws {
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        NSApp.activate(ignoringOtherApps: true)

        // 1. Launch opens a blank drawing that boots the editor.
        let ok = await waitFor { front()?.isReady == true }
        check(ok, "launch: blank window with running editor")
        guard ok, let doc = frontDocument(), let editor = doc.editor, let window = editor.window else { return }
        window.makeKeyAndOrderFront(nil)
        try await sleep(1.0)

        check(try await js(editor, "return window.isSecureContext") as? Bool == true, "web: secure context")
        let foreign = try await js(editor, """
            return performance.getEntriesByType('resource').map(e => e.name)
              .filter(n => !n.startsWith('app://'))
        """) as? [String] ?? ["?"]
        check(foreign.isEmpty, "offline: no network requests \(foreign)")
        check(doc.isPristine && !doc.isDocumentEdited, "doc: starts pristine")

        // 2. Draw with the real input pipeline: "r" then drag.
        try await drawRectangle(in: editor, at: CGPoint(x: 300, y: 300))
        check(try await count(editor) == 1, "draw: rectangle created via mouse")
        check(await waitFor { doc.isDocumentEdited }, "doc: marked edited after drawing")

        try await drawRectangle(in: editor, at: CGPoint(x: 600, y: 300))
        check(try await count(editor) == 2, "draw: second rectangle")

        // 3. ⌘Z through the keyboard undoes exactly one step (no double undo
        //    from the Edit menu key equivalent).
        try await key(editor, "z", [.command])
        let afterUndo = try await count(editor)
        check(afterUndo == 1, "keyboard ⌘Z undoes once (count \(afterUndo))")
        // Edit menu (mouse) redo / undo.
        NSApp.sendAction(#selector(EditorWindowController.editorRedo(_:)), to: nil, from: nil)
        try await sleep(0.4)
        check(try await count(editor) == 2, "Edit > Redo")
        NSApp.sendAction(#selector(EditorWindowController.editorUndo(_:)), to: nil, from: nil)
        try await sleep(0.4)
        check(try await count(editor) == 1, "Edit > Undo")

        // 4. Save to a file (what "Save As" does after the panel).
        let fileA = tmp.appendingPathComponent("Diagram.excalidraw")
        try await save(doc, to: fileA, .saveAsOperation)
        check(doc.fileURL == fileA && !doc.isDocumentEdited, "save as: document now file-backed and clean")
        check(elementCount(inFile: fileA) == 1, "save as: file contains the drawing (\(elementCount(inFile: fileA)))")
        let name = await waitForAsync { (try? await js(editor, "return window.__excalidrawAPI.getName()")) as? String == "Diagram" }
        check(name, "save as: editor name follows file name")

        // 5. ⌘S on the keyboard is routed to the native document save.
        try await drawRectangle(in: editor, at: CGPoint(x: 450, y: 500))
        check(await waitFor { doc.isDocumentEdited }, "doc: edited again")
        try await key(editor, "s", [.command])
        check(await waitFor { !doc.isDocumentEdited && elementCount(inFile: fileA) == 2 }, "keyboard ⌘S saves the file")

        // 6. Opening a file replaces a pristine blank window.
        NSDocumentController.shared.newDocument(nil)
        guard let blank = frontDocument(), blank !== doc else { return check(false, "new window") }
        check(await waitFor { blank.editor?.isReady == true }, "new window boots")
        let fileB = tmp.appendingPathComponent("Copy.excalidraw")
        try FileManager.default.copyItem(at: fileA, to: fileB)
        let opened = try await open(fileB)
        check(await waitFor { opened.editor?.isReady == true }, "open: editor boots with file")
        let openedCount = try await count(opened.editor!)
        check(openedCount == 2, "open: drawing loaded from file (\(openedCount))")
        check(!NSDocumentController.shared.documents.contains(blank), "open: blank window was replaced")
        check(await waitFor(timeout: 3) { opened.isDocumentEdited } == false, "open: loading does not mark edited")

        // 7. Invalid files are rejected with an error.
        let bad = tmp.appendingPathComponent("Bad.excalidraw")
        try Data("{\"hello\":1}".utf8).write(to: bad)
        let badOpen: Bool = await withCheckedContinuation { continuation in
            NSDocumentController.shared.openDocument(withContentsOf: bad, display: false) { document, _, error in
                continuation.resume(returning: document == nil && error != nil)
            }
        }
        check(badOpen, "open: invalid file rejected")

        // 8. The library is shared live between windows and persisted.
        _ = try await js(editor, """
            const api = window.__excalidrawAPI;
            await api.updateLibrary({ libraryItems: [{ id: 'selftest-item', status: 'unpublished',
              created: Date.now(), elements: api.getSceneElements().slice(0, 1) }], merge: true });
        """)
        check(await waitFor { LibraryStore.shared.json?.contains("selftest-item") == true }, "library: saved by native store")
        let ids = try await libraryIDs(opened.editor!)
        check(ids.contains("selftest-item"), "library: pushed to the other window")

        // 9. Library file import (.excalidrawlib).
        let lib = tmp.appendingPathComponent("Shapes.excalidrawlib")
        let libItems = try await js(editor, """
            // A different shape than the one already in the library (merging dedupes).
            const el = window.__excalidrawAPI.getSceneElements()[1];
            return JSON.stringify({ type: 'excalidrawlib', version: 2, source: 'selftest',
              libraryItems: [{ id: 'imported-item', status: 'published', created: 1, elements: [el] }] });
        """) as? String ?? ""
        try Data(libItems.utf8).write(to: lib)
        NSDocumentController.shared.openDocument(withContentsOf: lib, display: true) { _, _, _ in }
        check(await waitFor { LibraryStore.shared.json?.contains("imported-item") == true }, "library: .excalidrawlib imported")

        // 11. Revert to saved reloads the file content.
        for e in EditorWindowController.all {
            // The import opened the library sidebar (with focus in its search box).
            _ = try await js(e, "window.__excalidrawAPI.updateScene({ appState: { openSidebar: null } }); document.activeElement?.blur();")
        }
        try await drawRectangle(in: opened.editor!, at: CGPoint(x: 750, y: 520))
        let beforeRevert = try await count(opened.editor!)
        check(beforeRevert == 3, "revert: precondition (\(beforeRevert) elements)")
        try opened.revert(toContentsOf: fileB, ofType: FileTypes.scene)
        check(await waitForAsync { (try? await count(opened.editor!)) == 2 }, "revert: back to saved contents")

        // Chinese handwriting font (Xiaolai) is served locally as well.
        let xiaolai = try await js(opened.editor!, """
            const faces = await document.fonts.load('20px Xiaolai', '你好，世界');
            const foreign = performance.getEntriesByType('resource').map(e => e.name)
              .filter(n => !n.startsWith('app://'));
            return faces.length > 0 && foreign.length === 0;
        """) as? Bool
        check(xiaolai == true, "fonts: Chinese font loads offline")

        if let path = ProcessInfo.processInfo.environment["EXCALIDRAW_SNAPSHOT"], !path.isEmpty {
            let image = try await opened.editor!.webView.takeSnapshot(configuration: nil)
            if let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }

        // 10. Image export: download flow writes a real PNG...
        let exportDir = tmp.appendingPathComponent("exports", isDirectory: true)
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        EditorWindowController.testDownloadDirectory = exportDir
        try await clickExport(in: opened.editor!, button: 0)
        let png = exportDir.appendingPathComponent("Copy.png")
        check(await waitFor(timeout: 10) {
            (try? Data(contentsOf: png))?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true
        }, "export: PNG written via download")
        try await clickExport(in: opened.editor!, button: 1)
        let svg = exportDir.appendingPathComponent("Copy.svg")
        check(await waitFor(timeout: 10) {
            (try? String(contentsOf: svg, encoding: .utf8))?.contains("<svg") == true
        }, "export: SVG written via download")

        // ...and normally asks where to save with a native panel.
        EditorWindowController.testDownloadDirectory = nil
        let openedWindow = opened.editor!.window!
        try await clickExport(in: opened.editor!, button: 0)
        let shown = await waitFor { openedWindow.attachedSheet is NSSavePanel }
        check(shown, "export: native save panel shown")
        if let sheet = openedWindow.attachedSheet {
            openedWindow.endSheet(sheet, returnCode: .cancel)
        }

        // 12. Saving never blocks the main thread on the editor (regression:
        //     the app froze for good when an edit, e.g. from an AI agent
        //     drawing, or ⌘S arrived while an autosave was in flight).
        try await agentAdd(opened.editor!, x: 300, y: 520)
        check(await waitFor { opened.isDocumentEdited }, "save race: precondition (edited)")
        let drawn = try await count(opened.editor!)
        // A large scene (or a busy editor) takes a while to serialize.
        _ = try await js(opened.editor!, """
            const d = window.desktop, serialize = d.serialize.bind(d);
            d.serialize = () => { const t = Date.now(); while (Date.now() - t < 400) {} return serialize(); };
        """)
        var autosaved = false
        opened.autosave(withImplicitCancellability: false) { _ in autosaved = true }
        try await sleep(0.15)
        opened.noteEdited()   // "changed" from the editor while the autosave runs
        opened.save(nil)      // ⌘S while the autosave runs
        let raceOK = await waitFor { autosaved && !opened.isDocumentEdited && elementCount(inFile: fileB) == drawn }
        check(raceOK, "save race: edit + ⌘S during autosave do not freeze (autosaved \(autosaved), "
              + "edited \(opened.isDocumentEdited), file \(elementCount(inFile: fileB))/\(drawn))")

        // Edits while the Save As panel is open (an agent keeps drawing).
        let openedWindow2 = opened.editor!.window!
        opened.saveAs(nil)
        check(await waitFor { openedWindow2.attachedSheet is NSSavePanel }, "save panel: shown")
        opened.noteEdited()
        check(opened.isDocumentEdited, "save panel: edit while the panel is open does not freeze")
        if let sheet = openedWindow2.attachedSheet { openedWindow2.endSheet(sheet, returnCode: .cancel) }
        try await sleep(0.5)

        // An agent's save_canvas right after drawing writes the latest scene.
        try await agentAdd(opened.editor!, x: 300, y: 300)
        let drawnAgain = try await count(opened.editor!)
        let agentError: Error? = await withCheckedContinuation { continuation in
            opened.saveWithLatestContents(to: fileB, for: .saveOperation) { continuation.resume(returning: $0) }
        }
        check(agentError == nil && elementCount(inFile: fileB) == drawnAgain,
              "save_canvas: writes the latest scene (\(elementCount(inFile: fileB))/\(drawnAgain))")

        // A stuck editor delays saving by the timeout at most, never forever.
        _ = try await js(opened.editor!, """
            const d = window.desktop, serialize = d.serialize;
            d.serialize = () => { const t = Date.now(); while (Date.now() - t < 3000) {} d.serialize = serialize; return serialize(); };
        """)
        ExcalidrawDocument.serializeTimeout = 1
        opened.noteEdited()
        var stuckSaved = false
        opened.autosave(withImplicitCancellability: false) { _ in stuckSaved = true }
        check(await waitFor(timeout: 2.5) { stuckSaved }, "stuck editor: autosave completes after the timeout")
        try await sleep(0.5)
        check(opened.isDocumentEdited, "stuck editor: unsaved edits stay marked")
        ExcalidrawDocument.serializeTimeout = 10
        try await sleep(1.5)  // the late answer arrives and is ignored

        // 13. Closing all windows (as on quit) writes the latest drawing.
        try await agentAdd(opened.editor!, x: 600, y: 650)
        let finalCount = try await count(opened.editor!)
        check(await waitFor { opened.isDocumentEdited }, "close: precondition (edited)")
        let closer = CloseObserver()
        NSDocumentController.shared.closeAllDocuments(
            withDelegate: closer,
            didCloseAllSelector: #selector(CloseObserver.documentController(_:didCloseAll:contextInfo:)),
            contextInfo: nil
        )
        check(await waitFor(timeout: 15) { closer.didCloseAll == true }, "close: all windows closed")
        check(elementCount(inFile: fileB) == finalCount,
              "close: latest drawing written (\(elementCount(inFile: fileB))/\(finalCount))")

        for document in NSDocumentController.shared.documents { document.close() }
    }

    private final class CloseObserver: NSObject {
        var didCloseAll: Bool?
        @objc func documentController(_ controller: NSDocumentController, didCloseAll: Bool, contextInfo: UnsafeMutableRawPointer?) {
            self.didCloseAll = didCloseAll
        }
    }

    private static func clickExport(in editor: EditorWindowController, button: Int) async throws {
        NSApp.sendAction(#selector(EditorWindowController.exportImage(_:)), to: nil, from: nil)
        _ = await waitForAsync {
            (try? await js(editor, "return document.querySelectorAll('.ImageExportModal__settings__buttons__button').length")) as? Int ?? 0 >= 2
        }
        _ = try await js(editor, "document.querySelectorAll('.ImageExportModal__settings__buttons__button')[\(button)].click()")
        try await sleep(1.0)
        _ = try await js(editor, "window.__excalidrawAPI.updateScene({ appState: { openDialog: null } })")
    }

    // MARK: Driving the UI

    /// Adds a rectangle the way an AI agent does (add_elements).
    private static func agentAdd(_ editor: EditorWindowController, x: Int, y: Int) async throws {
        let ok = try await js(editor, """
            const r = await window.desktop.agent('add', { animate: false,
              elements: [{ type: 'rectangle', x: \(x), y: \(y), width: 120, height: 80 }] });
            return r.ok;
        """) as? Bool
        if ok != true { check(false, "agent add at \(x),\(y)") }
    }

    private static func drawRectangle(in editor: EditorWindowController, at point: CGPoint) async throws {
        if editor.window?.isKeyWindow == false {
            editor.window?.makeKeyAndOrderFront(nil)
            try await sleep(0.3)
        }
        try await key(editor, "r", [])
        try await sleep(0.2)
        try await drag(editor, from: point, to: CGPoint(x: point.x + 140, y: point.y + 90))
    }

    private static func key(
        _ editor: EditorWindowController,
        _ chars: String,
        _ modifiers: NSEvent.ModifierFlags,
        keyCode: UInt16? = nil
    ) async throws {
        guard let window = editor.window else { return }
        let codes: [String: UInt16] = ["a": 0, "s": 1, "z": 6, "r": 15, "o": 31]
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: chars, charactersIgnoringModifiers: chars,
                isARepeat: false, keyCode: keyCode ?? codes[chars] ?? 0
            )!
            NSApp.sendEvent(event)
        }
        try await sleep(0.4)
    }

    private static func drag(_ editor: EditorWindowController, from: CGPoint, to: CGPoint) async throws {
        guard let window = editor.window else { return }
        // Points are in web-view coordinates (top-left origin).
        func windowPoint(_ p: CGPoint) -> CGPoint {
            editor.webView.convert(CGPoint(x: p.x, y: editor.webView.bounds.height - p.y), to: nil)
        }
        func send(_ type: NSEvent.EventType, _ p: CGPoint) {
            let event = NSEvent.mouseEvent(
                with: type, location: windowPoint(p), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            )!
            window.sendEvent(event)
        }
        send(.mouseMoved, from)
        try await sleep(0.05)
        send(.leftMouseDown, from)
        for i in 1...10 {
            try await sleep(0.03)
            let t = CGFloat(i) / 10
            send(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
        }
        send(.leftMouseUp, to)
        try await sleep(0.4)
    }

    // MARK: Helpers

    private static func check(_ condition: Bool, _ name: String) {
        print("\(condition ? "PASS" : "FAIL")  \(name)")
        fflush(stdout)
        if !condition { failures += 1 }
    }

    private static func front() -> EditorWindowController? { frontDocument()?.editor }

    private static func frontDocument() -> ExcalidrawDocument? {
        (NSDocumentController.shared.currentDocument ?? NSDocumentController.shared.documents.last) as? ExcalidrawDocument
    }

    private static func sleep(_ seconds: Double) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private static func waitFor(timeout: Double = 8, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await sleep(0.05)
        }
        return condition()
    }

    private static func waitForAsync(timeout: Double = 8, _ condition: () async -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await sleep(0.1)
        }
        return false
    }

    private static func js(_ editor: EditorWindowController, _ script: String) async throws -> Any? {
        try await editor.webView.callAsyncJavaScript(script, arguments: [:], contentWorld: .page)
    }

    private static func count(_ editor: EditorWindowController) async throws -> Int {
        try await js(editor, "return window.__excalidrawAPI.getSceneElements().length") as? Int ?? -1
    }

    private static func libraryIDs(_ editor: EditorWindowController) async throws -> [String] {
        try await js(editor, """
            let items = [];
            await window.__excalidrawAPI.updateLibrary({ libraryItems: (current) => { items = current; return current; } });
            return items.map(i => i.id);
        """) as? [String] ?? []
    }

    private static func elementCount(inFile url: URL) -> Int {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let elements = json["elements"] as? [Any] else { return -1 }
        return elements.count
    }

    private static func save(_ doc: ExcalidrawDocument, to url: URL, _ op: NSDocument.SaveOperationType) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            doc.saveWithLatestContents(to: url, for: op) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    private static func open(_ url: URL) async throws -> ExcalidrawDocument {
        try await withCheckedThrowingContinuation { continuation in
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
                if let document = document as? ExcalidrawDocument {
                    continuation.resume(returning: document)
                } else {
                    continuation.resume(throwing: error ?? AppError.make("open failed"))
                }
            }
        }
    }
}
#endif
