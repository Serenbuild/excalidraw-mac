import AppKit
import UniformTypeIdentifiers
import WebKit

/// A document window hosting the web editor, plus the bridge to it.
final class EditorWindowController: NSWindowController, NSWindowDelegate {
    static var all: [EditorWindowController] {
        NSDocumentController.shared.documents.flatMap(\.windowControllers)
            .compactMap { $0 as? EditorWindowController }
    }

    static var front: EditorWindowController? {
        (NSDocumentController.shared.currentDocument as? ExcalidrawDocument)?.editor
            ?? all.first
    }

    #if DEBUG
    /// Self-test: save downloads here without showing a panel.
    static var testDownloadDirectory: URL?
    #endif

    private var exports: [ObjectIdentifier: ExportDestination] = [:]
    let webView: WKWebView
    /// Short number AI agents use to address this window ("canvas 2").
    let canvasID: Int
    private static var nextCanvasID = 1
    /// True once the editor is mounted and `window.desktop` is installed.
    private(set) var isReady = false
    private var whenReady: [() -> Void] = []

    private var excalidrawDocument: ExcalidrawDocument? { document as? ExcalidrawDocument }

    init() {
        canvasID = Self.nextCanvasID
        Self.nextCanvasID += 1

        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(WebAssetSchemeHandler.shared, forURLScheme: WebAssetSchemeHandler.scheme)
        configuration.websiteDataStore = .default()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false

        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 820), configuration: configuration)
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsMagnification = false
        webView.underPageBackgroundColor = .windowBackgroundColor
        #if DEBUG
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        #endif

        let window = NSWindow(
            contentRect: webView.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 640, height: 480)
        window.contentView = webView
        window.center()

        super.init(window: window)

        shouldCascadeWindows = true
        window.delegate = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        configuration.userContentController.addScriptMessageHandler(
            ScriptMessageProxy(self), contentWorld: .page, name: "native"
        )
        webView.load(URLRequest(url: WebAssetSchemeHandler.url(
            path: "/index.html",
            query: [URLQueryItem(name: "theme", value: Preferences.theme)]
        )))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func windowWillClose(_ notification: Notification) {
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    override func synchronizeWindowTitleWithDocumentName() {
        super.synchronizeWindowTitleWithDocumentName()
        updateName()
    }

    /// Keeps the editor's drawing name (used for exports) in sync with the file.
    func updateName() {
        guard isReady, let name = excalidrawDocument?.exportName else { return }
        call("window.desktop.setName(name)", ["name": name])
    }

    // MARK: Swift -> JS

    private func call(
        _ script: String,
        _ arguments: [String: Any] = [:],
        completion: ((Result<Any, Error>) -> Void)? = nil
    ) {
        let run = { [weak self] in
            guard let self else { return }
            self.webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
                if case .failure(let error) = result {
                    logError("JS call failed (\(script)): \(error.localizedDescription)")
                }
                completion?(result)
            }
        }
        if isReady { run() } else { whenReady.append(run) }
    }

    func serialize(_ completion: @escaping (Result<String, Error>) -> Void) {
        call("return window.desktop.serialize().json") { result in
            completion(result.flatMap { value in
                guard let json = value as? String else {
                    return .failure(AppError.make("Unexpected editor response", code: NSFileWriteUnknownError))
                }
                return .success(json)
            })
        }
    }

    func loadContent(_ content: String) {
        call("await window.desktop.load(content)", ["content": content])
    }

    func applyLibrary(_ json: String) {
        call("await window.desktop.setLibrary(json)", ["json": json])
    }

    func importLibrary(_ content: String) {
        call("await window.desktop.importLibrary(content)", ["content": content])
    }

    func applyPreferences() {
        var prefs: [String: Any] = ["theme": Preferences.theme]
        if let language = Preferences.language { prefs["lang"] = language }
        call("window.desktop.setPreferences(prefs)", ["prefs": prefs])
    }

    private func perform(_ command: String) {
        call("window.desktop.perform(command)", ["command": command])
    }

    // MARK: AI agents (see AgentServer.swift and web/src/agent.ts)

    /// Runs `block` once the editor is mounted (immediately if it already is).
    func whenEditorReady(_ block: @escaping () -> Void) {
        if isReady { block() } else { whenReady.append(block) }
    }

    /// Runs one drawing operation in the editor; JSON in, JSON out.
    func runAgent(_ operation: String, _ params: [String: Any], completion: @escaping (Result<Any, AgentFailure>) -> Void) {
        let json = (try? JSONSerialization.data(withJSONObject: params))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        call(
            "return JSON.stringify(await window.desktop.agent(operation, JSON.parse(params)))",
            ["operation": operation, "params": json]
        ) { result in
            switch result {
            case .failure(let error):
                completion(.failure(AgentFailure("editor error: \(error.localizedDescription)")))
            case .success(let value):
                guard let text = value as? String,
                      let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
                else {
                    return completion(.failure(AgentFailure("unexpected editor response")))
                }
                if object["ok"] as? Bool == true {
                    completion(.success(object["result"] ?? NSNull()))
                } else {
                    completion(.failure(AgentFailure(object["error"] as? String ?? "unknown editor error")))
                }
            }
        }
    }

    /// Shows or hides the "<agent> is drawing…" badge.
    func setAgentActivity(_ label: String?) {
        call("window.desktop.setAgentActivity(label)", ["label": label ?? NSNull()])
    }

    /// Makes sure the user can watch the agent draw, without stealing focus
    /// from the terminal they are typing in.
    func revealForAgent() {
        guard let window else { return }
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !window.isVisible || !window.occlusionState.contains(.visible) {
            window.orderFrontRegardless()
        }
    }

    // MARK: JS -> Swift

    fileprivate func handle(_ body: Any, reply: @escaping (Any?, String?) -> Void) {
        guard let message = body as? [String: Any], let type = message["type"] as? String else {
            return reply(nil, "invalid message")
        }

        switch type {
        case "ready":
            // The page asks for its document; the editor mounts afterwards.
            reply(bootPayload(), nil)

        case "editorReady":
            isReady = true
            reply(nil, nil)
            let pending = whenReady
            whenReady = []
            pending.forEach { $0() }

        case "changed":
            excalidrawDocument?.noteEdited()
            reply(nil, nil)

        case "getLibrary":
            reply(LibraryStore.shared.json ?? NSNull(), nil)

        case "saveLibrary":
            if let json = message["json"] as? String {
                LibraryStore.shared.save(json, from: self)
            }
            reply(nil, nil)

        case "setPreference":
            let value = message["value"] as? String
            switch message["key"] as? String {
            case "theme": Preferences.theme = value ?? "system"
            case "lang": Preferences.language = value
            default: break
            }
            for editor in Self.all where editor !== self { editor.applyPreferences() }
            reply(nil, nil)

        case "command":
            reply(nil, nil)
            switch message["name"] as? String {
            case "open": NSDocumentController.shared.openDocument(nil)
            case "save": excalidrawDocument?.save(nil)
            case "saveAs": excalidrawDocument?.saveAs(nil)
            case "newWindow": NSDocumentController.shared.newDocument(nil)
            case "connectAgents": ConnectAgentsPanel.show()
            default: break
            }

        case "log":
            logError("[web] \(message["message"] as? String ?? "")")
            reply(nil, nil)

        default:
            reply(nil, "unknown message type \(type)")
        }
    }

    private func bootPayload() -> [String: Any] {
        [
            // After a web process crash, the newest scene we have (not just
            // the last saved one).
            "content": excalidrawDocument?.latestContents ?? NSNull(),
            "name": excalidrawDocument?.exportName ?? "Untitled",
            "theme": Preferences.theme,
            "lang": Preferences.language ?? NSNull(),
            "preferredLanguages": Locale.preferredLanguages,
        ]
    }

    // MARK: Menu actions (Edit / File / Help menus)

    @objc func editorUndo(_ sender: Any?) { perform("undo") }
    @objc func editorRedo(_ sender: Any?) { perform("redo") }
    @objc func editorSelectAll(_ sender: Any?) { perform("selectAll") }
    @objc func editorHelp(_ sender: Any?) { perform("help") }
    @objc func exportImage(_ sender: Any?) { perform("exportImage") }
}

// MARK: - Navigation, windows, panels

extension EditorWindowController: WKNavigationDelegate, WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        if action.shouldPerformDownload {
            return decisionHandler(.download)
        }
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
            return decisionHandler(.cancel)
        }
        let isMainFrame = action.targetFrame?.isMainFrame ?? true

        if scheme == WebAssetSchemeHandler.scheme {
            return decisionHandler(.allow)
        }
        if !isMainFrame {
            // Embedded web content on the canvas (YouTube etc.).
            return decisionHandler(["http", "https", "about", "data", "blob"].contains(scheme) ? .allow : .cancel)
        }
        // Links never replace the editor: open them in the default browser.
        if ["http", "https", "mailto"].contains(scheme) {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    /// `window.open` / target=_blank links.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }

    /// `<input type=file>`: inserting images, importing libraries.
    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping ([URL]?) -> Void
    ) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { response in
            completionHandler(response == .OK ? panel.urls : nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        guard let window else { return completionHandler() }
        alert.beginSheetModal(for: window) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L10n.s("OK", "好"))
        alert.addButton(withTitle: L10n.s("Cancel", "取消"))
        guard let window else { return completionHandler(false) }
        alert.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        // Recover from a crashed web process with the last saved contents.
        logError("web content process terminated, reloading")
        isReady = false
        webView.reload()
    }
}

// MARK: - Downloads (image export)

extension EditorWindowController: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        func stage(_ url: URL) {
            do {
                let destination = try ExportDestination(url)
                self.exports[ObjectIdentifier(download)] = destination
                completionHandler(destination.staging)
            } catch {
                completionHandler(nil)
                if let window = self.window { NSAlert(error: error).beginSheetModal(for: window) }
            }
        }
        #if DEBUG
        if let folder = Self.testDownloadDirectory {
            return stage(folder.appendingPathComponent((suggestedFilename as NSString).lastPathComponent))
        }
        #endif
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let ext = (suggestedFilename as NSString).pathExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
        }
        if let folder = excalidrawDocument?.fileURL?.deletingLastPathComponent() {
            panel.directoryURL = folder
        }
        guard let window else { return completionHandler(nil) }
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return completionHandler(nil) }
            stage(url)
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let destination = exports.removeValue(forKey: ObjectIdentifier(download)) else { return }
        do { try destination.publish() }
        catch {
            if let window { NSAlert(error: error).beginSheetModal(for: window) }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        exports.removeValue(forKey: ObjectIdentifier(download))
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}

// MARK: - Weak message handler (avoids a retain cycle through WebKit)

private final class ScriptMessageProxy: NSObject, WKScriptMessageHandlerWithReply {
    weak var target: EditorWindowController?

    init(_ target: EditorWindowController) {
        self.target = target
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping (Any?, String?) -> Void
    ) {
        guard let target else { return replyHandler(nil, "window closed") }
        guard message.webView === target.webView,
              acceptsEditorMessage(mainFrame: message.frameInfo.isMainFrame,
                                   url: message.frameInfo.request.url) else {
            return replyHandler(nil, "untrusted editor frame")
        }
        target.handle(message.body, reply: replyHandler)
    }
}
