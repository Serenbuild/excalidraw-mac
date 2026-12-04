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
                "An offline macOS app for Excalidraw (MIT License).\nAll drawings stay on this Mac.",
                "Excalidraw 的离线 macOS 版（MIT 许可证）。\n所有绘图都只保存在这台 Mac 上。",
                "Excalidraw 的離線 macOS 版（MIT 授權）。\n所有繪圖都只儲存在這台 Mac 上。"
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
