import Foundation

/// A launcher script at a fixed path
/// (~/Library/Application Support/Excalidraw/excalidraw-mcp) that AI tools
/// are configured with instead of the app's own executable. The app rewrites
/// it on every launch with its current location, and the script falls back
/// to looking the app up, so AI tool configs keep working when the app is
/// moved or updated.
enum MCPLauncher {
    static var url: URL { AppPaths.dataDirectory.appendingPathComponent("excalidraw-mcp") }

    static func shellQuoted(_ path: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+"))
        if path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Writes the script, unless this copy of the app runs from a temporary
    /// place (the DMG, App Translocation) or is a debug build using the real
    /// data folder.
    static func install() {
        #if DEBUG
        guard ProcessInfo.processInfo.environment["EXCALIDRAW_DATA_DIR"] != nil else { return }
        #endif
        guard !ConnectAgentsPanel.isTemporaryLocation else { return }

        let script = makeScript(appPath: Bundle.main.bundlePath)
        if (try? String(contentsOf: url, encoding: .utf8)) == script { return }
        do {
            try Data(script.utf8).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        } catch {
            logError("writing the MCP launcher failed: \(error.localizedDescription)")
        }
    }

    private static func makeScript(appPath: String) -> String {
        let bundleID = Bundle.main.bundleIdentifier ?? "local.excalidraw-mac"
        return """
        #!/bin/sh
        # Starts the MCP server of Excalidraw for Mac for AI tools (Claude Code,
        # Codex, Grok…). Excalidraw.app rewrites this file each time it starts,
        # so AI tools configured with this path keep working when the app is
        # moved or updated. Safe to delete: the app recreates it.

        APP=\(shellQuoted(appPath))
        EXE=Contents/MacOS/Excalidraw

        if [ ! -x "$APP/$EXE" ]; then
          APP=""
          for candidate in /Applications/Excalidraw.app "$HOME/Applications/Excalidraw.app"; do
            if [ -x "$candidate/$EXE" ]; then APP="$candidate"; break; fi
          done
        fi
        if [ -z "$APP" ]; then
          APP=$(mdfind "kMDItemCFBundleIdentifier == '\(bundleID)'" 2>/dev/null | while IFS= read -r candidate; do
            case "$candidate" in (/Volumes/*|*/AppTranslocation/*) continue ;; esac
            if [ -x "$candidate/$EXE" ]; then echo "$candidate"; break; fi
          done)
        fi
        if [ -z "$APP" ]; then
          echo "Excalidraw.app was not found. Move it to Applications, open it once, then try again." >&2
          exit 1
        fi
        exec "$APP/$EXE" --mcp

        """
    }
}
