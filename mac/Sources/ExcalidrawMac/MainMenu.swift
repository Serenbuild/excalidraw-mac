import AppKit

/// The menu bar, built in code (no nib), localized via `L10n`.
enum MainMenu {
    static func build() -> NSMenu {
        let appName = ProcessInfo.processInfo.processName
        let main = NSMenu()

        // App
        main.addSubmenu("", [
            item(L10n.s("About \(appName)", "关于 \(appName)"), #selector(AppDelegate.showAbout(_:))),
            .separator(),
            item(L10n.s("Connect AI Tools…", "连接 AI 工具…", "連接 AI 工具…"), #selector(AppDelegate.showConnectAgents(_:))),
            .separator(),
            servicesItem(),
            .separator(),
            item(L10n.s("Hide \(appName)", "隐藏 \(appName)"), #selector(NSApplication.hide(_:)), "h"),
            item(L10n.s("Hide Others", "隐藏其他", "隱藏其他"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item(L10n.s("Show All", "全部显示", "全部顯示"), #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            item(L10n.s("Quit \(appName)", "退出 \(appName)", "結束 \(appName)"), #selector(NSApplication.terminate(_:)), "q"),
        ])

        // File
        main.addSubmenu(L10n.s("File", "文件", "檔案"), [
            item(L10n.s("New", "新建", "新增"), #selector(NSDocumentController.newDocument(_:)), "n"),
            item(L10n.s("Open…", "打开…", "開啟…"), #selector(NSDocumentController.openDocument(_:)), "o"),
            recentItem(),
            .separator(),
            item(L10n.s("Close", "关闭", "關閉"), #selector(NSWindow.performClose(_:)), "w"),
            item(L10n.s("Save", "保存", "儲存"), #selector(NSDocument.save(_:)), "s"),
            item(L10n.s("Save As…", "另存为…", "另存新檔…"), #selector(NSDocument.saveAs(_:)), "s", [.command, .shift]),
            item(L10n.s("Duplicate", "复制", "複製"), #selector(NSDocument.duplicate(_:))),
            item(L10n.s("Rename…", "重新命名…"), #selector(NSDocument.rename(_:))),
            item(L10n.s("Move To…", "移到…"), #selector(NSDocument.move(_:))),
            item(L10n.s("Revert to Saved", "复原到上次存储的版本", "回復到上次儲存的版本"), #selector(NSDocument.revertToSaved(_:))),
            .separator(),
            item(L10n.s("Export Image…", "导出图片…", "輸出圖片…"), #selector(EditorWindowController.exportImage(_:)), "e", [.command, .shift]),
        ])

        // Edit. Undo/Redo/Select All go to the editor; clipboard items go
        // through WebKit so the editor receives real copy/cut/paste events.
        main.addSubmenu(L10n.s("Edit", "编辑", "編輯"), [
            item(L10n.s("Undo", "撤销", "還原"), #selector(EditorWindowController.editorUndo(_:)), "z"),
            item(L10n.s("Redo", "重做"), #selector(EditorWindowController.editorRedo(_:)), "z", [.command, .shift]),
            .separator(),
            item(L10n.s("Cut", "剪切", "剪下"), #selector(NSText.cut(_:)), "x"),
            item(L10n.s("Copy", "拷贝", "拷貝"), #selector(NSText.copy(_:)), "c"),
            item(L10n.s("Paste", "粘贴", "貼上"), #selector(NSText.paste(_:)), "v"),
            item(L10n.s("Select All", "全选", "全選"), #selector(EditorWindowController.editorSelectAll(_:)), "a"),
        ])

        // View
        main.addSubmenu(L10n.s("View", "显示", "顯示方式"), [
            item(L10n.s("Enter Full Screen", "进入全屏幕", "進入全螢幕"), #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])

        // Window
        let window = main.addSubmenu(L10n.s("Window", "窗口", "視窗"), [
            item(L10n.s("Minimize", "最小化", "縮到最小"), #selector(NSWindow.performMiniaturize(_:)), "m"),
            item(L10n.s("Zoom", "缩放", "縮放"), #selector(NSWindow.performZoom(_:))),
            .separator(),
            item(L10n.s("Bring All to Front", "前置全部窗口", "將此程式所有視窗移至最前"), #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = window

        // Help
        let help = main.addSubmenu(L10n.s("Help", "帮助", "輔助說明"), [
            item(L10n.s("Excalidraw Help & Shortcuts", "Excalidraw 帮助与快捷键", "Excalidraw 說明與快速鍵"), #selector(EditorWindowController.editorHelp(_:)), "?"),
            item(L10n.s("Connect AI Tools…", "连接 AI 工具…", "連接 AI 工具…"), #selector(AppDelegate.showConnectAgents(_:))),
            .separator(),
            item(L10n.s("Acknowledgements", "致谢与开源许可证", "致謝與開源授權"), #selector(AppDelegate.showAcknowledgements(_:))),
        ])
        NSApp.helpMenu = help

        return main
    }

    private static func item(
        _ title: String,
        _ action: Selector,
        _ key: String = "",
        _ modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            item.keyEquivalentModifierMask = modifiers
        }
        return item
    }

    private static func servicesItem() -> NSMenuItem {
        let services = NSMenu()
        NSApp.servicesMenu = services
        let item = NSMenuItem(title: L10n.s("Services", "服务", "服務"), action: nil, keyEquivalent: "")
        item.submenu = services
        return item
    }

    /// AppKit fills in a submenu that contains a `clearRecentDocuments:` item.
    private static func recentItem() -> NSMenuItem {
        let recent = NSMenu(title: "Open Recent")
        recent.addItem(item(L10n.s("Clear Menu", "清除菜单", "清除選單"), #selector(NSDocumentController.clearRecentDocuments(_:))))
        let item = NSMenuItem(title: L10n.s("Open Recent", "打开最近使用", "打開最近使用過的檔案"), action: nil, keyEquivalent: "")
        item.submenu = recent
        return item
    }
}

private extension NSMenu {
    @discardableResult
    func addSubmenu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let submenu = NSMenu(title: title)
        items.forEach(submenu.addItem)
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = submenu
        addItem(holder)
        return submenu
    }
}
