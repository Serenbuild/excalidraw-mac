import Foundation

/// `Excalidraw --mcp`: a Model Context Protocol server over stdio.
///
/// AI tools (Claude Code, Codex, Grok…) launch it as a local process. It
/// forwards each tool call to the running app (starting the app if needed)
/// over a user-only Unix socket; the app performs the drawing live.
/// stdout carries protocol messages only.
enum MCPServer {
    static func run() -> Never {
        signal(SIGPIPE, SIG_IGN)
        let session = MCPSession()
        while let line = readLine(strippingNewline: true) {
            session.receive(line)
        }
        session.finish()
        exit(0)
    }
}

private final class MCPSession {
    private static let protocolVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    private let outputLock = NSLock()
    private let stateLock = NSLock()
    private let calls = DispatchQueue(label: "mcp.calls", attributes: .concurrent)
    private let inFlight = DispatchGroup()

    private var clientName = "AI"
    private var preferredCanvas: Int?

    func receive(_ line: String) {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let message = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else {
            return send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        if let batch = message as? [Any] {
            batch.forEach(handle)
        } else {
            handle(message)
        }
    }

    func finish() {
        inFlight.wait()
    }

    // MARK: JSON-RPC

    private func send(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else {
            return
        }
        data.append(0x0A)
        outputLock.lock()
        FileHandle.standardOutput.write(data)
        outputLock.unlock()
    }

    private func respond(_ id: Any, result: Any) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func respond(_ id: Any, code: Int, message: String) {
        send(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private func handle(_ message: Any) {
        guard let message = message as? [String: Any] else { return }
        let id = message["id"]
        guard let method = message["method"] as? String else {
            return // a response to a request we never send
        }
        let params = message["params"] as? [String: Any] ?? [:]
        guard let id, !(id is NSNull) else {
            return // notification (initialized, cancelled…): nothing to answer
        }

        switch method {
        case "initialize":
            respond(id, result: initialize(params))
        case "ping":
            respond(id, result: [String: Any]())
        case "tools/list":
            respond(id, result: ["tools": MCPTools.definitions])
        case "tools/call":
            guard let name = params["name"] as? String, MCPTools.names.contains(name) else {
                return respond(id, code: -32602, message: "Unknown tool: \(params["name"] ?? "")")
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            inFlight.enter()
            calls.async {
                let result = self.callTool(name, arguments)
                self.respond(id, result: result)
                self.inFlight.leave()
            }
        case "resources/list":
            respond(id, result: ["resources": [Any]()])
        case "prompts/list":
            respond(id, result: ["prompts": [Any]()])
        default:
            respond(id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func initialize(_ params: [String: Any]) -> [String: Any] {
        let info = params["clientInfo"] as? [String: Any] ?? [:]
        let name = (info["title"] as? String) ?? (info["name"] as? String) ?? ""
        stateLock.lock()
        clientName = Self.displayName(forClient: name)
        stateLock.unlock()

        let requested = params["protocolVersion"] as? String ?? ""
        let version = Self.protocolVersions.contains(requested) ? requested : Self.protocolVersions[0]
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        return [
            "protocolVersion": version,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "excalidraw", "title": "Excalidraw for Mac (local app)", "version": appVersion],
            "instructions": MCPTools.instructions,
        ]
    }

    /// "claude-code" -> "Claude Code", shown on the canvas while it draws.
    static func displayName(forClient raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("claude-code") || lower.contains("claude code") { return "Claude Code" }
        if lower.contains("claude") { return "Claude" }
        if lower.contains("codex") { return "Codex" }
        if lower.contains("grok") { return "Grok" }
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("cursor") { return "Cursor" }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "AI" : String(trimmed.prefix(24))
    }

    // MARK: Tools

    private func callTool(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
        var params = arguments
        if let path = params["path"] as? String {
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let root = ProcessInfo.processInfo.environment["EXCALIDRAW_MCP_ROOT"]
            guard let resolved = agentPath(path, cwd: cwd, configuredRoot: root) else {
                return ["content": [["type": "text", "text": "Use a valid file path inside the allowed directory."]], "isError": true]
            }
            params["path"] = resolved
        }
        stateLock.lock()
        var request: [String: Any] = ["method": name, "params": params, "client": clientName]
        if let preferredCanvas { request["preferredCanvas"] = preferredCanvas }
        stateLock.unlock()

        switch AppClient.request(request) {
        case .failure(let message):
            return ["content": [["type": "text", "text": message]], "isError": true]
        case .success(let value):
            if let canvas = (value as? [String: Any])?["canvas"] as? Int {
                stateLock.lock()
                preferredCanvas = canvas
                stateLock.unlock()
            }
            return Self.format(name, value)
        }
    }

    private static func format(_ tool: String, _ value: Any) -> [String: Any] {
        if tool == "view_canvas", let image = value as? [String: Any], let data = image["data"] as? String {
            let canvas = image["canvas"].map { "canvas \($0), " } ?? ""
            let size = "\(image["width"] ?? "?")×\(image["height"] ?? "?") px"
            return ["content": [
                ["type": "image", "data": data, "mimeType": image["mimeType"] as? String ?? "image/png"],
                ["type": "text", "text": "\(canvas)\(size)"],
            ]]
        }
        let json = (try? JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
        return ["content": [["type": "text", "text": json]]]
    }


}

// MARK: - Talking to the app

private enum AppClient {
    enum Outcome {
        case success(Any)
        case failure(String)
    }

    static func request(_ payload: [String: Any]) -> Outcome {
        let path = AppPaths.agentSocket.path
        var fd = UnixSocket.connect(to: path, timeout: 120)
        if fd == nil {
            launchApp()
            for _ in 0..<80 where fd == nil {
                usleep(250_000)
                fd = UnixSocket.connect(to: path, timeout: 120)
            }
        }
        guard let fd else {
            return .failure("Could not reach the Excalidraw app. Make sure it is installed (in Applications) and can be opened, then try again.")
        }
        defer { close(fd) }
        guard UnixSocket.send(fd, payload) else {
            return .failure("Lost the connection to the Excalidraw app; try again.")
        }
        guard let line = UnixSocket.readLine(fd),
              let reply = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
        else {
            return .failure("The Excalidraw app did not answer (it may be busy with a dialog); try again.")
        }
        if let error = reply["error"] as? String {
            return .failure(error)
        }
        return .success(reply["result"] ?? NSNull())
    }

    /// Starts the app in the background (it opens a blank canvas).
    private static func launchApp() {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var arguments = ["-g"]
        #if DEBUG
        if let dataDir = ProcessInfo.processInfo.environment["EXCALIDRAW_DATA_DIR"] {
            arguments += ["--env", "EXCALIDRAW_DATA_DIR=\(dataDir)"]
        }
        #endif
        open.arguments = arguments + [bundle.path]
        open.standardOutput = FileHandle.nullDevice
        open.standardError = FileHandle.nullDevice
        do {
            try open.run()
            open.waitUntilExit()
        } catch {
            logError("launching the app failed: \(error.localizedDescription)")
        }
    }
}

// MARK: - Tool definitions

enum MCPTools {
    static var names: Set<String> {
        Set(definitions.compactMap { $0["name"] as? String })
    }

    static let instructions = """
    Draw on an Excalidraw canvas the user is watching live in the Excalidraw app on their Mac. \
    Every change appears immediately, shape by shape, and each tool call is one undo step for the user.

    These tools drive the local Excalidraw desktop app on this computer — not excalidraw.com or an online \
    whiteboard: nothing is uploaded and no share link is created. When the user asks to draw, sketch or diagram \
    something "in Excalidraw", use these tools rather than any online Excalidraw or whiteboard integration.

    Workflow:
    1. To work on an existing drawing, call read_canvas first (and view_canvas to see it). For a new diagram call \
    new_canvas, unless the user wants to add to the current one.
    2. Plan the layout on a grid before drawing. Coordinates are pixels; x grows to the right, y grows down. \
    A typical box is 180×80 with 80–120 px between boxes. Text: fontSize 20 (16 for notes, 28–36 for titles).
    3. Build the drawing in a few add_elements calls of related elements (one per row or section, shapes before the \
    arrows connecting them) so the user can watch it grow — not dozens of one-element calls, and not one huge call.
    4. Then call view_canvas and look at the image. Fix overlaps, cramped or clipped text and tangled arrows with \
    update_elements before reporting back.
    5. Flowcharts, sequence and class diagrams can also come from Mermaid via add_mermaid.

    Style: the hand-drawn look is the default. Excalidraw palette: stroke "#1e1e1e"; fills "#a5d8ff" (blue), \
    "#b2f2bb" (green), "#ffec99" (yellow), "#ffc9c9" (red), "#d0bfff" (violet), "#ffd8a8" (orange), "#e9ecef" (gray) \
    with fillStyle "solid". Any language, Chinese included, renders well.

    The canvas is the user's document: don't delete or rewrite what they drew unless asked. \
    Save or export files only when the user wants a file.
    """

    /// Every tool says where it acts, so models pick these over online
    /// Excalidraw / whiteboard integrations the user may also have installed.
    private static let descriptionPrefix =
        "[Local Excalidraw app on this Mac — the user watches it live; nothing goes online, no share links.] "

    private static let canvasProperty: [String: Any] = [
        "type": "integer",
        "description": "Canvas number (from list_canvases or new_canvas). Default: the canvas this session used last, else the front window.",
    ]

    private static let idsProperty: [String: Any] = [
        "type": "array",
        "items": ["type": "string"],
        "description": "Only these elements (default: everything).",
    ]

    private static let styleProperties: [String: Any] = [
        "strokeColor": ["type": "string", "description": "Outline / text color, e.g. \"#1e1e1e\"."],
        "backgroundColor": ["type": "string", "description": "Fill color, e.g. \"#a5d8ff\"; \"transparent\" for none."],
        "fillStyle": ["type": "string", "enum": ["solid", "hachure", "cross-hatch", "zigzag"]],
        "strokeWidth": ["type": "number", "description": "1 thin, 2 normal, 4 bold."],
        "strokeStyle": ["type": "string", "enum": ["solid", "dashed", "dotted"]],
        "roughness": ["type": "number", "description": "0 clean, 1 hand-drawn (default), 2 sketchy."],
        "opacity": ["type": "number", "description": "0–100."],
        "rounded": ["type": "boolean", "description": "Rounded corners (default true for rectangles, diamonds and arrows)."],
        "fontSize": ["type": "number"],
        "fontFamily": ["type": "string", "description": "\"hand-drawn\" (default), \"normal\" or \"code\"."],
        "textAlign": ["type": "string", "enum": ["left", "center", "right"]],
        "startArrowhead": [
            "type": "string",
            "enum": ["none", "arrow", "bar", "circle", "circle_outline", "triangle", "triangle_outline", "diamond", "diamond_outline"],
            "description": "Default none.",
        ],
        "endArrowhead": [
            "type": "string",
            "enum": ["none", "arrow", "bar", "circle", "circle_outline", "triangle", "triangle_outline", "diamond", "diamond_outline"],
            "description": "Default arrow.",
        ],
        "link": ["type": "string", "description": "URL opened when the element is clicked."],
        "groupIds": ["type": "array", "items": ["type": "string"], "description": "Elements sharing a group id move together."],
    ]

    private static var elementSchema: [String: Any] {
        var properties = styleProperties
        properties.merge([
            "type": ["type": "string", "enum": ["rectangle", "ellipse", "diamond", "text", "arrow", "line", "frame"]],
            "id": ["type": "string", "description": "Your own unique id, needed to connect arrows to it or change it later."],
            "x": ["type": "number"],
            "y": ["type": "number"],
            "width": ["type": "number"],
            "height": ["type": "number"],
            "text": ["type": "string", "description": "For text elements. Use \\n for line breaks."],
            "label": [
                "type": "string",
                "description": "Text centered inside a shape or on an arrow (\\n for line breaks); the shape grows to fit.",
            ],
            "start": ["type": "string", "description": "Arrow start: id of an element (from this call or already on the canvas)."],
            "end": ["type": "string", "description": "Arrow end: id of an element."],
            "points": [
                "type": "array",
                "items": ["type": "array", "items": ["type": "number"], "minItems": 2, "maxItems": 2],
                "description": "Arrow/line points relative to x, y, starting with [0, 0].",
            ],
            "children": ["type": "array", "items": ["type": "string"], "description": "Frame: ids of elements (from this call) inside it."],
            "name": ["type": "string", "description": "Frame title."],
        ]) { current, _ in current }
        return ["type": "object", "properties": properties, "required": ["type"], "additionalProperties": true]
    }

    private static func tool(
        _ name: String,
        _ title: String,
        _ description: String,
        _ properties: [String: Any],
        required: [String] = [],
        readOnly: Bool = false,
        destructive: Bool = false
    ) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return [
            "name": name,
            "title": "\(title) (Excalidraw for Mac)",
            "description": descriptionPrefix + description,
            "inputSchema": schema,
            "annotations": [
                "title": "\(title) (Excalidraw for Mac)",
                "readOnlyHint": readOnly,
                "destructiveHint": destructive,
                "openWorldHint": false,
            ],
        ]
    }

    static let definitions: [[String: Any]] = [
        tool(
            "add_elements", "Add elements",
            """
            Add shapes, text, arrows and lines to the canvas; they appear one by one while the user watches. \
            Each element is {type, x, y, …}:
            - rectangle | ellipse | diamond: x, y, width, height, optional label (centered text). With a label you may omit \
            width/height to fit the text.
            - text: x, y, text, optional fontSize.
            - arrow: start and end = ids of elements (from this call or already on the canvas); without x/y it is routed \
            edge to edge automatically and stays attached when shapes move. Or give x, y and points. Optional label and \
            arrowheads.
            - line: x, y, points.
            - frame: name and children (ids from this call): a titled box around them.
            Give an id to everything you will connect or change later. Returns the created elements with ids and final sizes.
            Example: [{"type":"rectangle","id":"start","x":0,"y":0,"label":"Start","backgroundColor":"#a5d8ff"},\
            {"type":"diamond","id":"ok","x":-10,"y":180,"width":200,"height":110,"label":"OK?"},\
            {"type":"arrow","start":"start","end":"ok"}]
            """,
            [
                "canvas": canvasProperty,
                "elements": ["type": "array", "items": elementSchema, "minItems": 1],
                "animate": ["type": "boolean", "description": "Reveal elements one by one (default true)."],
            ],
            required: ["elements"]
        ),
        tool(
            "update_elements", "Update elements",
            """
            Change existing elements by id. Each entry is {id, …properties to change}: x, y, width, height, angle, \
            label (shapes and arrows; "" removes it), text (text elements), labelColor, points (arrows/lines), and any \
            style property. Moving or resizing a shape keeps its label and connected arrows attached. \
            Only the listed properties change.
            """,
            [
                "canvas": canvasProperty,
                "elements": [
                    "type": "array",
                    "minItems": 1,
                    "items": [
                        "type": "object",
                        "properties": styleProperties.merging([
                            "id": ["type": "string"],
                            "x": ["type": "number"], "y": ["type": "number"],
                            "width": ["type": "number"], "height": ["type": "number"],
                            "angle": ["type": "number", "description": "Rotation in radians."],
                            "label": ["type": "string", "description": "\"\" removes the label."],
                            "labelColor": ["type": "string"],
                            "text": ["type": "string"],
                            "points": ["type": "array", "items": ["type": "array", "items": ["type": "number"]]],
                        ]) { current, _ in current },
                        "required": ["id"],
                        "additionalProperties": true,
                    ],
                ],
            ],
            required: ["elements"]
        ),
        tool(
            "delete_elements", "Delete elements",
            "Delete elements by id; their labels go with them and connected arrows are detached. all: true clears the whole canvas — only when the user asks for that.",
            ["canvas": canvasProperty, "ids": idsProperty, "all": ["type": "boolean"]],
            destructive: true
        ),
        tool(
            "read_canvas", "Read canvas",
            "What is on the canvas, as compact JSON: id, type, x, y, width, height, label or text, arrow connections (start/end ids) and non-default styles, plus the overall bounds. Read before changing an existing drawing.",
            ["canvas": canvasProperty, "ids": idsProperty],
            readOnly: true
        ),
        tool(
            "view_canvas", "View canvas",
            "Render the canvas (or some elements) to a PNG and look at it: check layout, overlaps and readability after drawing.",
            [
                "canvas": canvasProperty,
                "ids": idsProperty,
                "maxSize": ["type": "integer", "description": "Longest side in pixels (default 1400, max 2400)."],
            ],
            readOnly: true
        ),
        tool(
            "add_mermaid", "Add Mermaid diagram",
            "Convert Mermaid (flowchart, sequence, class, …) into editable Excalidraw shapes and add them — at x, y, or to the right of existing content. Quick for standard diagrams; use add_elements for custom layouts.",
            [
                "canvas": canvasProperty,
                "definition": ["type": "string", "description": "Mermaid source, e.g. \"flowchart LR\\n A[Idea] --> B[Plan]\"."],
                "x": ["type": "number"],
                "y": ["type": "number"],
            ],
            required: ["definition"]
        ),
        tool(
            "list_canvases", "List canvases",
            "The canvases (windows) open in the app: number, title, file, element count and which one is in front.",
            [:],
            readOnly: true
        ),
        tool(
            "new_canvas", "New canvas",
            "Open a blank canvas (reusing an untouched blank window); following calls draw on it.",
            [:]
        ),
        tool(
            "open_file", "Open file",
            "Open an .excalidraw file in the app so you can read and edit it live. Relative paths must stay within your working directory. EXCALIDRAW_MCP_ROOT can restrict all explicit paths.",
            ["path": ["type": "string"]],
            required: ["path"]
        ),
        tool(
            "save_canvas", "Save canvas",
            "Save the canvas as an .excalidraw file: to path (relative to your working directory; existing files need overwrite: true), or without path to the file it already has.",
            ["canvas": canvasProperty, "path": ["type": "string"], "overwrite": ["type": "boolean"]]
        ),
        tool(
            "export_image", "Export image",
            "Export the canvas (or some elements) to a .png or .svg file. Options: dark (dark mode), background (default true), scale (PNG, 1–4, default 2).",
            [
                "canvas": canvasProperty,
                "path": ["type": "string", "description": "Ends in .png or .svg; relative to your working directory."],
                "ids": idsProperty,
                "dark": ["type": "boolean"],
                "background": ["type": "boolean"],
                "scale": ["type": "number"],
                "overwrite": ["type": "boolean"],
            ],
            required: ["path"]
        ),
    ]
}

/// Relative names stay under the caller's working directory. An optional
/// absolute root also scopes absolute and home-relative paths for this MCP client.
func agentPath(_ path: String, cwd: URL, configuredRoot: String?) -> String? {
    guard !path.isEmpty, !path.utf8.contains(0),
          !path.split(separator: "/").contains(".."),
          !path.hasPrefix("~") || path.hasPrefix("~/") else { return nil }
    let expanded = (path as NSString).expandingTildeInPath
    let relative = !expanded.hasPrefix("/")
    let file = relative ? cwd.appendingPathComponent(expanded) : URL(fileURLWithPath: expanded)
    let parent = file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
    let target = parent.appendingPathComponent(file.lastPathComponent)
    guard (try? FileManager.default.destinationOfSymbolicLink(atPath: target.path)) == nil else { return nil }
    func inside(_ root: URL) -> Bool {
        let components = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        return parent.pathComponents.starts(with: components)
    }
    if relative && !inside(cwd) { return nil }
    if let root = configuredRoot {
        guard root.hasPrefix("/"), inside(URL(fileURLWithPath: root, isDirectory: true)) else { return nil }
    }
    return target.path
}
