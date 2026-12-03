import AppKit

final class DocumentController: NSDocumentController {
    override func openDocument(
        withContentsOf url: URL,
        display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void
    ) {
        // Library files are not documents: merge them into the shared library.
        if url.pathExtension.lowercased() == "excalidrawlib" {
            LibraryStore.importLibraryFile(at: url)
            completionHandler(nil, false, nil)
            return
        }

        // Like TextEdit: opening a file replaces a blank, untouched window.
        let blank = documents.compactMap { $0 as? ExcalidrawDocument }.filter(\.isPristine)

        super.openDocument(withContentsOf: url, display: displayDocument) { document, wasAlreadyOpen, error in
            if let document, !wasAlreadyOpen, error == nil, blank.count == 1,
               let old = blank.first, old !== document {
                if let frame = old.windowControllers.first?.window?.frame {
                    document.windowControllers.first?.window?.setFrame(frame, display: true)
                }
                old.close()
            }
            completionHandler(document, wasAlreadyOpen, error)
        }
    }
}
