import WebKit

/// Serves the bundled web editor (Contents/Resources/web) at `app://excalidraw/`.
///
/// A custom scheme (instead of file:// or a localhost server) gives the page a
/// stable, secure origin with no open network port, so storage, workers and
/// crypto.subtle all work exactly like on https.
final class WebAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let scheme = "app"
    static let host = "excalidraw"
    static let shared = WebAssetSchemeHandler()

    static func url(path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = path
        components.queryItems = query.isEmpty ? nil : query
        return components.url!
    }

    private let root: URL = {
        let resources = Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")
        return resources.appendingPathComponent("web", isDirectory: true).standardizedFileURL
    }()

    private static let mimeTypes: [String: String] = [
        "html": "text/html; charset=utf-8",
        "js": "text/javascript; charset=utf-8",
        "mjs": "text/javascript; charset=utf-8",
        "css": "text/css; charset=utf-8",
        "json": "application/json; charset=utf-8",
        "woff2": "font/woff2",
        "woff": "font/woff",
        "ttf": "font/ttf",
        "svg": "image/svg+xml",
        "png": "image/png",
        "jpg": "image/jpeg",
        "ico": "image/x-icon",
        "wasm": "application/wasm",
        "txt": "text/plain; charset=utf-8",
    ]

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host == Self.host else {
            return respond(task, status: 404)
        }
        var path = url.path
        if path.isEmpty || path == "/" {
            path = "/index.html"
        }
        let file = root.appendingPathComponent(String(path.dropFirst())).standardizedFileURL

        // Never serve anything outside the bundled web folder.
        guard file.path.hasPrefix(root.path + "/"),
              let data = try? Data(contentsOf: file, options: .mappedIfSafe)
        else {
            logError("asset not found: \(path)")
            return respond(task, status: 404)
        }

        let mime = Self.mimeTypes[file.pathExtension.lowercased()] ?? "application/octet-stream"
        respond(task, status: 200, data: data, headers: [
            "Content-Type": mime,
            "Content-Length": String(data.count),
            "Cache-Control": "no-cache",
        ])
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
        // Responses are produced synchronously in `start`, nothing to cancel.
    }

    private func respond(
        _ task: WKURLSchemeTask,
        status: Int,
        data: Data = Data(),
        headers: [String: String] = [:]
    ) {
        let url = task.request.url ?? Self.url(path: "/")
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers
        ) else { return }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
}
