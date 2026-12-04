import AppKit

/// The personal shape library, shared by all windows and stored at
/// ~/Library/Application Support/Excalidraw/library.json.
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var json: String?
    private let fileURL: URL

    private init() {
        fileURL = AppPaths.dataDirectory.appendingPathComponent("library.json")
        json = try? String(contentsOf: fileURL, encoding: .utf8)
    }

    /// Persists the library and pushes it to every other open window.
    func save(_ newJSON: String, from source: EditorWindowController?) {
        guard newJSON != json else { return }
        json = newJSON
        do {
            try Data(newJSON.utf8).write(to: fileURL, options: .atomic)
        } catch {
            logError("saving library failed: \(error.localizedDescription)")
        }
        for editor in EditorWindowController.all where editor !== source {
            editor.applyLibrary(newJSON)
        }
    }

    /// Adds the items of an .excalidrawlib file to the library, showing them
    /// in the front window (or a new one if none is open).
    static func importLibraryFile(at url: URL) {
        let content: String
        do {
            content = try String(contentsOf: url, encoding: .utf8)
        } catch {
            NSApp.presentError(error)
            return
        }
        if let editor = EditorWindowController.front {
            editor.importLibrary(content)
            editor.window?.makeKeyAndOrderFront(nil)
            return
        }
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            (document as? ExcalidrawDocument)?.editor?.importLibrary(content)
        } catch {
            NSApp.presentError(error)
        }
    }
}
