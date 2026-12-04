import AppKit

/// "Connect AI Tools…": the one-time commands that register this app as an
/// MCP server with Claude Code, Codex, Grok or any other MCP client.
enum ConnectAgentsPanel {
    private struct Entry {
        let title: String
        let text: String
    }

    /// Keeps the copy buttons' target alive while the alert is shown.
    private static var target: CopyTarget?

    static var executablePath: String {
        Bundle.main.executableURL?.path ?? "/Applications/Excalidraw.app/Contents/MacOS/Excalidraw"
    }

    /// Running from the DMG or from a temporary "translocated" copy: the path
    /// would stop working later.
    static var isTemporaryLocation: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    private static func shellQuoted(_ path: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "/._-+"))
        if path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static var entries: [Entry] {
        let exe = shellQuoted(executablePath)
        let json = """
        {"mcpServers": {"excalidraw": {"command": "\(executablePath)", "args": ["--mcp"]}}}
        """
        return [
            Entry(title: "Claude Code", text: "claude mcp add --scope user excalidraw -- \(exe) --mcp"),
            Entry(title: "Codex", text: "codex mcp add excalidraw -- \(exe) --mcp"),
            Entry(title: "Grok", text: "grok mcp add --scope user excalidraw \(exe) -- --mcp"),
            Entry(title: L10n.s("Other tools (JSON config)", "其他工具（JSON 配置）", "其他工具（JSON 設定）"), text: json),
        ]
    }

    /// AI tools start `Excalidraw --mcp` directly, not through Finder, so the
    /// download quarantine flag the user already cleared by opening the app
    /// once could still block them. The user approved this app, so drop the
    /// flag from our own bundle (same as `xattr -dr com.apple.quarantine`).
    private static func clearQuarantine() {
        let bundle = Bundle.main.bundleURL
        var paths = [bundle.path]
        if let walker = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { paths.append(url.path) }
        }
        for path in paths {
            removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
    }

    static func show() {
        if !isTemporaryLocation { clearQuarantine() }
        let alert = makeAlert()
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
        target = nil
    }

    #if DEBUG
    /// Test hook: renders the panel to a PNG (EXCALIDRAW_CONNECT_SNAPSHOT).
    static func snapshot(to path: String) {
        let alert = makeAlert()
        alert.layout()
        guard let view = alert.window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    #endif

    private static func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = L10n.s("Connect AI Tools", "连接 AI 工具", "連接 AI 工具")
        alert.informativeText = L10n.s(
            "Run the command for your AI tool once in Terminal, then restart the tool. After that, ask it to draw in Excalidraw — for example “draw our login flow in Excalidraw” — and watch it appear here.\n\nEverything stays on this Mac: the AI tool talks to this app directly.",
            "在终端里运行对应 AI 工具的命令（只需一次），然后重启这个工具。之后对它说“在 Excalidraw 里画一下登录流程”这类话，就能在这里看着它一笔一笔画出来。\n\n全程在这台 Mac 上完成：AI 工具直接和这个 App 通信。",
            "在終端機裡執行對應 AI 工具的指令（只需一次），然後重新啟動這個工具。之後對它說「在 Excalidraw 裡畫一下登入流程」這類話，就能在這裡看著它一筆一筆畫出來。\n\n全程在這台 Mac 上完成：AI 工具直接和這個 App 通訊。"
        )
        if isTemporaryLocation {
            alert.alertStyle = .warning
            alert.informativeText = L10n.s(
                "First drag Excalidraw into the Applications folder and open it from there. These commands contain the app's location, and the current one is temporary.",
                "请先把 Excalidraw 拖到“应用程序”文件夹，再从那里打开它。下面的命令里写的是 App 所在的位置，而现在这个位置是临时的。",
                "請先把 Excalidraw 拖到「應用程式」檔案夾，再從那裡打開它。下面的指令裡寫的是 App 所在的位置，而現在這個位置是暫時的。"
            ) + "\n\n" + alert.informativeText
        }

        let copyTarget = CopyTarget()
        target = copyTarget
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        let width: CGFloat = 520

        for entry in entries {
            let title = NSTextField(labelWithString: entry.title)
            title.font = .boldSystemFont(ofSize: NSFont.systemFontSize)

            let command = NSTextField(wrappingLabelWithString: entry.text)
            command.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            command.isSelectable = true
            command.preferredMaxLayoutWidth = width - 90
            command.widthAnchor.constraint(equalToConstant: width - 90).isActive = true

            let copy = NSButton(title: L10n.s("Copy", "拷贝", "拷貝"), target: copyTarget, action: #selector(CopyTarget.copy(_:)))
            copy.bezelStyle = .rounded
            copy.controlSize = .small
            copy.identifier = NSUserInterfaceItemIdentifier(entry.text)
            copy.setContentHuggingPriority(.required, for: .horizontal)

            let row = NSStackView(views: [command, copy])
            row.orientation = .horizontal
            row.alignment = .top
            row.spacing = 8

            stack.addArrangedSubview(title)
            stack.addArrangedSubview(row)
            stack.setCustomSpacing(4, after: title)
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        stack.layoutSubtreeIfNeeded()
        stack.frame = NSRect(origin: .zero, size: NSSize(width: width, height: stack.fittingSize.height))
        alert.accessoryView = stack
        alert.addButton(withTitle: L10n.s("Done", "完成"))
        return alert
    }

    private final class CopyTarget: NSObject {
        @objc func copy(_ sender: NSButton) {
            guard let text = sender.identifier?.rawValue else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            sender.title = L10n.s("Copied", "已拷贝", "已拷貝")
        }
    }
}
