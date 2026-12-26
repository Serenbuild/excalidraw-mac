import AppKit

/// Listens for requests from `Excalidraw --mcp` processes (one per AI tool
/// session) on a user-only Unix socket. Nothing here touches the network.
///
/// Protocol: the client connects, sends one JSON line
/// `{"method", "params", "client", "preferredCanvas"}` and gets back one
/// line, `{"result": …}` or `{"error": "…"}`.
final class AgentServer {
    static let shared = AgentServer()

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [ObjectIdentifier: AgentConnection] = [:]

    func start() {
        do {
            let fd = try UnixSocket.listen(at: AppPaths.agentSocket.path)
            listenFD = fd
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setEventHandler { [weak self] in self?.acceptPending() }
            source.resume()
            acceptSource = source
        } catch {
            logError("agent server: \(error)")
        }
    }

    func stop() {
        guard listenFD >= 0 else { return }
        acceptSource?.cancel()
        close(listenFD)
        listenFD = -1
        unlink(AppPaths.agentSocket.path)
    }

    private func acceptPending() {
        while true {
            let fd = accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            // Accepted sockets inherit O_NONBLOCK; replies are written blocking.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
            UnixSocket.noSigPipe(fd)
            let connection = AgentConnection(fd: fd) { [weak self] closed in
                self?.connections[ObjectIdentifier(closed)] = nil
            }
            connections[ObjectIdentifier(connection)] = connection
        }
    }
}

private final class AgentConnection {
    private let fd: Int32
    private let source: DispatchSourceRead
    private let onClose: (AgentConnection) -> Void
    private var buffer = Data()
    private var isClosed = false

    init(fd: Int32, onClose: @escaping (AgentConnection) -> Void) {
        self.fd = fd
        self.onClose = onClose
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in self?.readAvailable() }
        source.resume()
    }

    private func readAvailable() {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let count = read(fd, &chunk, chunk.count)
        guard count > 0 else { return finish() }
        buffer.append(contentsOf: chunk[0..<count])
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(Data(line))
        }
    }

    private func finish() {
        guard !isClosed else { return }
        isClosed = true
        source.cancel()
        onClose(self)
    }

    private func handle(_ line: Data) {
        guard let request = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              let method = request["method"] as? String
        else {
            return send(["error": "invalid request"])
        }
        let context = AgentCommands.Context(
            client: (request["client"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "AI",
            preferredCanvas: AgentCommands.canvasNumber(request["preferredCanvas"])
        )
        let params = request["params"] as? [String: Any] ?? [:]
        // Keep the connection alive until the reply is written.
        AgentCommands.run(method, params, context) { [self] result in
            switch result {
            case .success(let value): send(["result": value])
            case .failure(let error): send(["error": error.message])
            }
        }
    }

    private func send(_ object: [String: Any]) {
        guard !isClosed else { return }
        if !UnixSocket.send(fd, object) {
            logError("agent server: reply could not be written")
        }
    }
}

// MARK: - Commands

struct AgentFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

enum AgentCommands {
    struct Context {
        /// Display name of the AI tool, e.g. "Claude Code".
        let client: String
        /// The canvas this session used last, if it is still open.
        let preferredCanvas: Int?
    }

    typealias Reply = (Result<Any, AgentFailure>) -> Void

    /// Tools that run inside the editor page (tool name -> agent.ts operation).
    private static let editorOperations: [String: String] = [
        "read_canvas": "read",
        "add_elements": "add",
        "update_elements": "update",
        "delete_elements": "delete",
        "add_mermaid": "mermaid",
        "view_canvas": "snapshot",
    ]
    private static let drawingOperations: Set<String> = ["add", "update", "delete", "mermaid"]

    static func canvasNumber(_ value: Any?) -> Int? {
        switch value {
        case let number as NSNumber: return number.intValue
        case let string as String: return Int(string.trimmingCharacters(in: .whitespaces))
        default: return nil
        }
    }

    static func run(_ method: String, _ params: [String: Any], _ context: Context, reply: @escaping Reply) {
        if let operation = editorOperations[method] {
            return withEditor(params, context, reply) { editor in
                runEditorOperation(operation, params, on: editor, context, reply)
            }
        }
        switch method {
        case "list_canvases": listCanvases(reply)
        case "new_canvas": newCanvas(reply)
        case "open_file": openFile(params, reply)
        case "save_canvas": withEditor(params, context, reply) { saveCanvas($0, params, reply) }
        case "export_image": withEditor(params, context, reply) { exportImage($0, params, reply) }
        #if DEBUG
        // Test hooks for scripts/mcp_selftest.py (not exposed as MCP tools).
        case "debug_undo", "debug_redo":
            withEditor(params, context, reply) { editor in
                method == "debug_undo" ? editor.editorUndo(nil) : editor.editorRedo(nil)
                reply(.success(["canvas": editor.canvasID]))
            }
        case "debug_agent_tools":
            // Runs in an isolated home when EXCALIDRAW_AGENT_HOME is set.
            let tool = (params["tool"] as? String).flatMap(AgentTool.init(rawValue:))
            let action = params["action"] as? String ?? "status"
            DispatchQueue.global().async {
                var output: [String: Any] = [:]
                if let tool, action != "status" {
                    let result = action == "connect" ? AgentTools.connect(tool) : AgentTools.disconnect(tool)
                    if case .failure(let error) = result { output["error"] = error.message }
                }
                output["states"] = AgentTools.allStates().map { state -> [String: Any] in
                    let status: String
                    switch state.status {
                    case .notInstalled: status = "notInstalled"
                    case .notConnected: status = "notConnected"
                    case .connected: status = "connected"
                    case .needsRepair: status = "needsRepair"
                    }
                    return [
                        "tool": state.tool.rawValue,
                        "status": status,
                        "cli": state.cli?.path ?? NSNull(),
                        "command": AgentTools.configuredCommand(state.tool) ?? NSNull(),
                    ]
                }
                DispatchQueue.main.async { reply(.success(output)) }
            }
        case "debug_snapshot":
            withEditor(params, context, reply) { editor in
                editor.webView.takeSnapshot(with: nil) { image, error in
                    guard let image, let tiff = image.tiffRepresentation,
                          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                          let path = params["path"] as? String
                    else {
                        return reply(.failure(AgentFailure("snapshot failed: \(error?.localizedDescription ?? "")")))
                    }
                    try? png.write(to: URL(fileURLWithPath: path))
                    reply(.success(["file": path]))
                }
            }
        #endif
        default: reply(.failure(AgentFailure("unknown method \(method)")))
        }
    }

    // MARK: Canvases

    private static var editors: [EditorWindowController] {
        EditorWindowController.all.sorted { $0.canvasID < $1.canvasID }
    }

    /// Front-most editor window, even while another app is active.
    private static var frontEditor: EditorWindowController? {
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? EditorWindowController }.first
            ?? EditorWindowController.front
    }

    private static func info(_ editor: EditorWindowController) -> [String: Any] {
        [
            "canvas": editor.canvasID,
            "title": editor.window?.title ?? "",
            "file": editor.document?.fileURL?.path ?? NSNull(),
        ]
    }

    /// The canvas to work on: the one named, else this session's last one,
    /// else the front window, else a new blank canvas.
    private static func withEditor(
        _ params: [String: Any],
        _ context: Context,
        _ reply: @escaping Reply,
        _ body: @escaping (EditorWindowController) -> Void
    ) {
        if params["canvas"] != nil, !(params["canvas"] is NSNull) {
            guard let number = canvasNumber(params["canvas"]),
                  let editor = editors.first(where: { $0.canvasID == number })
            else {
                let open = editors.map { String($0.canvasID) }.joined(separator: ", ")
                return reply(.failure(AgentFailure(
                    "No canvas \(params["canvas"]!). Open canvases: \(open.isEmpty ? "none" : open). Use list_canvases or new_canvas."
                )))
            }
            return body(editor)
        }
        if let preferred = context.preferredCanvas,
           let editor = editors.first(where: { $0.canvasID == preferred }) {
            return body(editor)
        }
        if let editor = frontEditor {
            return body(editor)
        }
        switch makeBlankCanvas() {
        case .success(let editor): body(editor)
        case .failure(let error): reply(.failure(error))
        }
    }

    /// Reuses an untouched blank window, otherwise opens a new one.
    private static func makeBlankCanvas() -> Result<EditorWindowController, AgentFailure> {
        let blank = NSDocumentController.shared.documents
            .compactMap { $0 as? ExcalidrawDocument }
            .first { $0.isPristine && $0.editor != nil }
        if let editor = blank?.editor {
            return .success(editor)
        }
        do {
            let document = try NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
            guard let editor = (document as? ExcalidrawDocument)?.editor else {
                return .failure(AgentFailure("could not open a new canvas"))
            }
            return .success(editor)
        } catch {
            return .failure(AgentFailure(error.localizedDescription))
        }
    }

    private static func listCanvases(_ reply: @escaping Reply) {
        let all = editors
        let front = frontEditor
        var results = [[String: Any]?](repeating: nil, count: all.count)
        let group = DispatchGroup()
        for (index, editor) in all.enumerated() {
            group.enter()
            editor.runAgent("info", [:]) { result in
                var entry = info(editor)
                entry["active"] = editor === front
                if case .success(let value as [String: Any]) = result {
                    entry.merge(value) { current, _ in current }
                }
                results[index] = entry
                group.leave()
            }
        }
        group.notify(queue: .main) {
            reply(.success(["canvases": results.compactMap { $0 }]))
        }
    }

    private static func newCanvas(_ reply: @escaping Reply) {
        switch makeBlankCanvas() {
        case .failure(let error):
            reply(.failure(error))
        case .success(let editor):
            editor.revealForAgent()
            editor.whenEditorReady { reply(.success(info(editor))) }
        }
    }

    private static func openFile(_ params: [String: Any], _ reply: @escaping Reply) {
        guard let path = params["path"] as? String, path.hasPrefix("/"), !path.utf8.contains(0) else {
            return reply(.failure(AgentFailure("`path` is required")))
        }
        let url = URL(fileURLWithPath: path)
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil,
              url.pathExtension.lowercased() == "excalidraw" else {
            return reply(.failure(AgentFailure("only .excalidraw files can be opened")))
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return reply(.failure(AgentFailure("file not found: \(url.path)")))
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { document, _, error in
            guard let editor = (document as? ExcalidrawDocument)?.editor else {
                return reply(.failure(AgentFailure(error?.localizedDescription ?? "could not open \(url.path)")))
            }
            editor.revealForAgent()
            editor.whenEditorReady { reply(.success(info(editor))) }
        }
    }

    // MARK: Editor operations

    private static func runEditorOperation(
        _ operation: String,
        _ params: [String: Any],
        on editor: EditorWindowController,
        _ context: Context,
        _ reply: @escaping Reply
    ) {
        let draws = drawingOperations.contains(operation)
        if draws {
            editor.revealForAgent()
            editor.setAgentActivity(L10n.s(
                "\(context.client) is drawing…",
                "\(context.client) 正在画图…",
                "\(context.client) 正在畫圖…"
            ))
        }
        editor.runAgent(operation, params) { result in
            if draws { editor.setAgentActivity(nil) }
            switch result {
            case .success(let value):
                var output = value as? [String: Any] ?? ["result": value]
                output["canvas"] = editor.canvasID
                reply(.success(output))
            case .failure(let error):
                reply(.failure(error))
            }
        }
    }

    private static func targetURL(_ params: [String: Any], extensions: [String]) -> Result<URL, AgentFailure> {
        guard let path = params["path"] as? String, path.hasPrefix("/"), !path.utf8.contains(0) else {
            return .failure(AgentFailure("`path` is required"))
        }
        var url = URL(fileURLWithPath: path)
        if url.pathExtension.isEmpty {
            url.appendPathExtension(extensions[0])
        } else if !extensions.contains(url.pathExtension.lowercased()) {
            return .failure(AgentFailure("the file name must end in .\(extensions.joined(separator: " or ."))"))
        }
        guard (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) == nil else {
            return .failure(AgentFailure("choose a file instead of a symbolic link"))
        }
        var isDirectory: ObjCBool = false
        let folder = url.deletingLastPathComponent().path
        guard FileManager.default.fileExists(atPath: folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failure(AgentFailure("folder does not exist: \(folder)"))
        }
        return .success(url)
    }

    private static func saveCanvas(_ editor: EditorWindowController, _ params: [String: Any], _ reply: @escaping Reply) {
        guard let document = editor.document as? ExcalidrawDocument else {
            return reply(.failure(AgentFailure("canvas has no document")))
        }
        let url: URL
        let operation: NSDocument.SaveOperationType
        if params["path"] != nil {
            switch targetURL(params, extensions: ["excalidraw"]) {
            case .failure(let error): return reply(.failure(error))
            case .success(let target): url = target
            }
            let isCurrentFile = url.standardizedFileURL == document.fileURL?.standardizedFileURL
            if !isCurrentFile, FileManager.default.fileExists(atPath: url.path), params["overwrite"] as? Bool != true {
                return reply(.failure(AgentFailure("\(url.path) already exists; pass overwrite: true to replace it")))
            }
            operation = isCurrentFile ? .saveOperation : .saveAsOperation
        } else if let current = document.fileURL {
            url = current
            operation = .saveOperation
        } else {
            return reply(.failure(AgentFailure("this canvas has never been saved; pass `path`")))
        }
        document.saveWithLatestContents(to: url, for: operation) { error in
            if let error {
                return reply(.failure(AgentFailure(error.localizedDescription)))
            }
            reply(.success(info(editor)))
        }
    }

    private static func exportImage(_ editor: EditorWindowController, _ params: [String: Any], _ reply: @escaping Reply) {
        let url: URL
        switch targetURL(params, extensions: ["png", "svg"]) {
        case .failure(let error): return reply(.failure(error))
        case .success(let target): url = target
        }
        if FileManager.default.fileExists(atPath: url.path), params["overwrite"] as? Bool != true {
            return reply(.failure(AgentFailure("\(url.path) already exists; pass overwrite: true to replace it")))
        }
        var options = params
        options["format"] = url.pathExtension.lowercased()
        editor.runAgent("exportImage", options) { result in
            switch result {
            case .failure(let error):
                reply(.failure(error))
            case .success(let value):
                let output = value as? [String: Any] ?? [:]
                let data: Data?
                if let svg = output["svg"] as? String {
                    data = Data(svg.utf8)
                } else {
                    data = (output["data"] as? String).flatMap { Data(base64Encoded: $0) }
                }
                guard let data else {
                    return reply(.failure(AgentFailure("export produced no data")))
                }
                do {
                    if params["overwrite"] as? Bool == true {
                        try data.write(to: url, options: .atomic)
                    } else {
                        try data.write(to: url, options: .withoutOverwriting)
                    }
                } catch {
                    return reply(.failure(AgentFailure(error.localizedDescription)))
                }
                var result: [String: Any] = ["file": url.path, "bytes": data.count, "canvas": editor.canvasID]
                result["width"] = output["width"]
                result["height"] = output["height"]
                reply(.success(result))
            }
        }
    }
}
