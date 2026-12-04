import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Preferences.applyAppearance()
        NSApp.mainMenu = MainMenu.build()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AgentServer.shared.start()
        MCPLauncher.install()
        #if !DEBUG
        ConnectAgentsPanel.showOnFirstLaunchIfUseful()
        #endif
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["EXCALIDRAW_CONNECT_SNAPSHOT"] {
            ConnectAgentsPanel.snapshot(to: path)
            exit(0)
        }
        if SelfTest.isEnabled { SelfTest.start() }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        AgentServer.shared.stop()
    }

    /// Licenses of Excalidraw, the fonts and all bundled packages.
    @objc func showAcknowledgements(_ sender: Any?) {
        guard let url = Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func showConnectAgents(_ sender: Any?) {
        ConnectAgentsPanel.show()
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        true
    }

    /// Clicking the Dock icon with no windows open starts a new drawing.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            NSDocumentController.shared.newDocument(nil)
        }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: L10n.s(
                "An unofficial offline macOS app built on the open-source Excalidraw editor (MIT License). Not affiliated with Excalidraw.\nAll drawings stay on this Mac.\nLicenses: Help → Acknowledgements.",
                "基于开源 Excalidraw 编辑器（MIT 许可证）的非官方离线 macOS 版，与 Excalidraw 官方无关。\n所有绘图都只保存在这台 Mac 上。\n开源许可证：帮助 → 致谢与开源许可证。",
                "基於開源 Excalidraw 編輯器（MIT 授權）的非官方離線 macOS 版，與 Excalidraw 官方無關。\n所有繪圖都只儲存在這台 Mac 上。\n開源授權：輔助說明 → 致謝與開源授權。"
            ),
            attributes: [
                .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
}
