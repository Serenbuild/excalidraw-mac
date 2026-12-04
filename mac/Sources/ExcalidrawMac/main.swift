import AppKit

// `Excalidraw --mcp`: run as an MCP server for AI tools (no UI in this process).
if CommandLine.arguments.dropFirst().contains("--mcp") {
    MCPServer.run()
}

// The first NSDocumentController created becomes `.shared`, so ours must be
// instantiated before AppKit touches the shared instance.
_ = DocumentController()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
