import AppKit
import SwiftUI

/// "Connect AI Tools": one click connects or disconnects Claude Code, Codex
/// and Grok (see AgentTools), plus the config for any other MCP client.
/// Shown once automatically when an AI tool is found on this Mac.
enum ConnectAgentsPanel {
    private static var controller: NSWindowController?
    private static var model: AgentToolsModel?
    private static let shownKey = "agentsOnboardingShown"

    /// Running from the DMG or from a temporary "translocated" copy: the
    /// location written into the launcher would stop working later.
    static var isTemporaryLocation: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
    }

    static func show() {
        if !isTemporaryLocation { prepareForAgents() }
        if controller == nil {
            let model = AgentToolsModel()
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.s("Connect AI Tools", "连接 AI 工具", "連接 AI 工具")
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ConnectAgentsView(model: model) { [weak window] in window?.close() })
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.center()
            controller = NSWindowController(window: window)
            Self.model = model
        }
        model?.messages = [:]
        model?.copiedConfig = false
        model?.refresh()
        NSApp.activate(ignoringOtherApps: true)
        controller?.window?.makeKeyAndOrderFront(nil)
    }

    /// First launch: offer the window if an AI tool is installed and none is
    /// connected yet. Asked again on later launches until it was shown once.
    static func showOnFirstLaunchIfUseful() {
        guard !UserDefaults.standard.bool(forKey: shownKey) else { return }
        DispatchQueue.global(qos: .utility).async {
            let states = AgentTools.allStates()
            let installed = states.contains { $0.status != .notInstalled }
            let configured = states.contains { $0.status == .connected || $0.status == .needsRepair }
            DispatchQueue.main.async {
                guard installed else { return }
                UserDefaults.standard.set(true, forKey: shownKey)
                if !configured {
                    // After the first drawing window is up.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { show() }
                }
            }
        }
    }

    /// AI tools start `Excalidraw --mcp` directly, not through Finder, so
    /// the download quarantine flag the user already cleared by opening the
    /// app once could still block them. The user approved this app, so drop
    /// the flag from our own bundle (same as `xattr -dr com.apple.quarantine`),
    /// and make sure the launcher script exists.
    private static func prepareForAgents() {
        let bundle = Bundle.main.bundleURL
        var paths = [bundle.path]
        if let walker = FileManager.default.enumerator(at: bundle, includingPropertiesForKeys: nil) {
            for case let url as URL in walker { paths.append(url.path) }
        }
        for path in paths {
            removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW)
        }
        MCPLauncher.install()
    }

    #if DEBUG
    /// Test hook: renders the window to a PNG (EXCALIDRAW_CONNECT_SNAPSHOT).
    static func snapshot(to path: String) {
        MCPLauncher.install()
        let model = AgentToolsModel()
        model.states = AgentTools.allStates()
        // Off screen there is no window behind the view: paint its background.
        let view = NSHostingView(rootView: ConnectAgentsView(model: model) {}
            .background(Color(nsColor: .windowBackgroundColor)))
        view.frame = NSRect(origin: .zero, size: view.fittingSize)
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    #endif
}

// MARK: - Model

final class AgentToolsModel: ObservableObject {
    struct Message: Equatable {
        let text: String
        let isError: Bool
    }

    @Published var states: [AgentToolState] = []
    @Published var busy: AgentTool?
    @Published var messages: [AgentTool: Message] = [:]
    @Published var copiedConfig = false

    func refresh() {
        DispatchQueue.global(qos: .userInitiated).async {
            let states = AgentTools.allStates()
            DispatchQueue.main.async { self.states = states }
        }
    }

    func connect(_ tool: AgentTool) {
        perform(tool, AgentTools.connect, success: L10n.s(
            "Connected. Restart \(tool.name) to start drawing.",
            "已连接。重启 \(tool.name) 后就能用了。",
            "已連接。重新啟動 \(tool.name) 後就能用了。"
        ))
    }

    func disconnect(_ tool: AgentTool) {
        perform(tool, AgentTools.disconnect, success: L10n.s(
            "Disconnected. Takes effect when \(tool.name) restarts.",
            "已断开。重启 \(tool.name) 后生效。",
            "已斷開。重新啟動 \(tool.name) 後生效。"
        ))
    }

    private func perform(
        _ tool: AgentTool,
        _ action: @escaping (AgentTool) -> Result<AgentToolState, AgentFailure>,
        success: String
    ) {
        guard busy == nil else { return }
        busy = tool
        messages[tool] = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let result = action(tool)
            let states = AgentTools.allStates()
            DispatchQueue.main.async {
                self.busy = nil
                self.states = states
                switch result {
                case .success:
                    self.messages[tool] = Message(text: success, isError: false)
                case .failure(let error):
                    self.messages[tool] = Message(text: error.message, isError: true)
                }
            }
        }
    }

    func copyConfig() {
        // CodeBuddy splits command on spaces, so pass the script as one argument.
        let json = """
        {"mcpServers": {"excalidraw": {"command": "/bin/sh", "args": ["\(MCPLauncher.url.path)"]}}}
        """
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(json, forType: .string)
        copiedConfig = true
    }
}

// MARK: - Views

struct ConnectAgentsView: View {
    @ObservedObject var model: AgentToolsModel
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.s("Let AI draw for you", "让 AI 帮你画图", "讓 AI 幫你畫圖"))
                        .font(.title2.weight(.semibold))
                    Text(L10n.s(
                        "Tell me a story and I'll draw it. It stays on your Mac, just for you.",
                        "你讲个故事，我把它画出来，就存你电脑里，不给别人看。",
                        "你講個故事，我把它畫出來，就存你電腦裡，不給別人看。"
                    ))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            if ConnectAgentsPanel.isTemporaryLocation {
                Label(L10n.s(
                    "First drag Excalidraw into the Applications folder and open it from there.",
                    "请先把 Excalidraw 拖到“应用程序”文件夹，再从那里打开它，然后再来连接。",
                    "請先把 Excalidraw 拖到「應用程式」檔案夾，再從那裡打開它，然後再來連接。"
                ), systemImage: "exclamationmark.triangle.fill")
                .foregroundColor(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                if model.states.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text(L10n.s("Looking for AI tools…", "正在查找 AI 工具…", "正在尋找 AI 工具…"))
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(20)
                    Divider()
                } else {
                    ForEach(model.states, id: \.tool) { state in
                        ToolRow(state: state, model: model)
                        Divider()
                    }
                }
                OtherToolsRow(model: model)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(10)
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: .separatorColor)))

            Text(L10n.s(
                "Connect once, restart the AI tool, then ask it to draw in Excalidraw. You can open this window again from the ☰ menu on the canvas.",
                "连接一次，重启 AI 工具，然后对它说“在 Excalidraw 里画……”就行。之后在画布左上角的 ☰ 菜单里也能再打开这个窗口。",
                "連接一次，重新啟動 AI 工具，然後對它說「在 Excalidraw 裡畫……」就行。之後在畫布左上角的 ☰ 選單裡也能再打開這個視窗。"
            ))
            .font(.callout)
            .foregroundColor(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            HStack {
                Spacer()
                Button(L10n.s("Done", "完成"), action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

private struct ToolRow: View {
    let state: AgentToolState
    @ObservedObject var model: AgentToolsModel
    @State private var showCommand = false

    private var tool: AgentTool { state.tool }
    private var isBusy: Bool { model.busy == tool }
    private var canRun: Bool {
        state.cli != nil && model.busy == nil && !ConnectAgentsPanel.isTemporaryLocation
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.name).font(.headline)
                    status
                }
                Spacer()
                if isBusy {
                    ProgressView().controlSize(.small)
                }
                buttons
            }
            if let message = model.messages[tool] {
                Text(message.text)
                    .font(.callout)
                    .foregroundColor(message.isError ? .red : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.status != .notInstalled {
                if state.cli == nil {
                    Text(L10n.s(
                        "Its command-line program was not found. Run this in Terminal instead:",
                        "没有找到它的命令行程序，可以在终端里运行这条命令来连接：",
                        "沒有找到它的命令列程式，可以在終端機裡執行這條指令來連接："
                    ))
                    .font(.callout)
                    .foregroundColor(.secondary)
                }
                DisclosureGroup(isExpanded: $showCommand) {
                    Text(tool.manualCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 4)
                } label: {
                    Text(L10n.s("Show command", "查看命令", "查看指令"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .onAppear { if state.cli == nil { showCommand = true } }
            }
        }
        .padding(14)
    }

    @ViewBuilder private var status: some View {
        switch state.status {
        case .connected:
            Label(L10n.s("Connected", "已连接", "已連接"), systemImage: "checkmark.circle.fill")
                .foregroundColor(.green)
        case .notConnected:
            Label(L10n.s("Not connected", "未连接", "未連接"), systemImage: "circle")
                .foregroundColor(.secondary)
        case .needsRepair:
            Label(L10n.s(
                "Needs repair: the app was moved or removed",
                "需要修复：App 被移动或删除过",
                "需要修復：App 被移動或刪除過"
            ), systemImage: "exclamationmark.triangle.fill")
            .foregroundColor(.orange)
        case .notInstalled:
            Text(L10n.s("Not installed", "未安装", "未安裝"))
                .foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var buttons: some View {
        switch state.status {
        case .notConnected:
            Button(L10n.s("Connect", "连接", "連接")) { model.connect(tool) }
                .buttonStyle(.borderedProminent)
                .disabled(!canRun)
        case .connected:
            Button(L10n.s("Disconnect", "断开", "斷開")) { model.disconnect(tool) }
                .disabled(!canRun)
        case .needsRepair:
            Button(L10n.s("Disconnect", "断开", "斷開")) { model.disconnect(tool) }
                .disabled(!canRun)
            Button(L10n.s("Repair", "修复", "修復")) { model.connect(tool) }
                .buttonStyle(.borderedProminent)
                .disabled(!canRun)
        case .notInstalled:
            EmptyView()
        }
    }
}

private struct OtherToolsRow: View {
    @ObservedObject var model: AgentToolsModel

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.s("Other AI tools", "其他 AI 工具", "其他 AI 工具")).font(.headline)
                Text(L10n.s(
                    "Paste the config into the tool's MCP settings.",
                    "把配置粘贴到它的 MCP 设置里。",
                    "把設定貼到它的 MCP 設定裡。"
                ))
                .foregroundColor(.secondary)
            }
            Spacer()
            Button(model.copiedConfig
                   ? L10n.s("Copied", "已拷贝", "已拷貝")
                   : L10n.s("Copy Config", "拷贝配置", "拷貝設定")) {
                model.copyConfig()
            }
        }
        .padding(14)
    }
}
