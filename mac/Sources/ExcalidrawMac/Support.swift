import AppKit
import os

let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ExcalidrawMac", category: "app")

/// Errors go to the unified log (Console.app); debug builds echo them to stderr.
func logError(_ message: String) {
    log.error("\(message, privacy: .public)")
    #if DEBUG
    FileHandle.standardError.write(Data("[error] \(message)\n".utf8))
    #endif
}

/// Minimal UI-string localization: Simplified / Traditional Chinese, else English.
enum L10n {
    private enum Language { case english, simplified, traditional }

    private static let language: Language = {
        guard let first = Locale.preferredLanguages.first, first.hasPrefix("zh") else {
            return .english
        }
        let traditional = first.contains("Hant") || first.hasSuffix("-TW")
            || first.hasSuffix("-HK") || first.hasSuffix("-MO")
        return traditional ? .traditional : .simplified
    }()

    static func s(_ en: String, _ hans: String, _ hant: String? = nil) -> String {
        switch language {
        case .english: return en
        case .simplified: return hans
        case .traditional: return hant ?? hans
        }
    }
}

/// App-wide preferences shared by every window.
enum Preferences {
    private static let defaults = UserDefaults.standard

    /// "light" | "dark" | "system"
    static var theme: String {
        get { defaults.string(forKey: "theme") ?? "system" }
        set {
            defaults.set(newValue, forKey: "theme")
            applyAppearance()
        }
    }

    /// Excalidraw language code, nil = follow macOS.
    static var language: String? {
        get { defaults.string(forKey: "language") }
        set { defaults.set(newValue, forKey: "language") }
    }

    /// Keep native chrome (title bar, panels) in sync with the editor theme.
    static func applyAppearance() {
        switch theme {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}

/// Where the app keeps its own data (~/Library/Application Support/Excalidraw).
enum AppPaths {
    static let dataDirectory: URL = {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var folder = support.appendingPathComponent("Excalidraw", isDirectory: true)
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["EXCALIDRAW_DATA_DIR"] {
            folder = URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    /// Unix socket the running app listens on for AI-agent requests.
    static var agentSocket: URL { dataDirectory.appendingPathComponent("agent.sock") }
}

enum AppError {
    static func make(_ message: String, code: Int = NSFileReadCorruptFileError) -> NSError {
        NSError(domain: NSCocoaErrorDomain, code: code, userInfo: [
            NSLocalizedDescriptionKey: message,
        ])
    }
}

/// Uniform type identifiers declared in Info.plist.
enum FileTypes {
    static let scene = "com.excalidraw.excalidraw"
    static let library = "com.excalidraw.excalidrawlib"
}
