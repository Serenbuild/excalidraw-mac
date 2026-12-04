import Foundation

/// The AI coding tools this app can connect to, how to find them, read
/// whether they are connected, and connect / disconnect them.
///
/// Status is read straight from each tool's own config file (read-only);
/// changes always go through the tool's official `mcp add` / `mcp remove`
/// commands, so their config files are never edited by hand.
enum AgentTool: String, CaseIterable, Identifiable {
    case claudeCode, codex, grok

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .grok: return "Grok"
        }
    }

    fileprivate var executable: String {
        switch self {
        case .claudeCode: return "claude"
        case .codex: return "codex"
        case .grok: return "grok"
        }
    }

    /// Install locations that are often missing from a GUI app's PATH.
    fileprivate func knownLocations(home: URL) -> [String] {
        let h = home.path
        var dirs = [
            "\(h)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin",
            "\(h)/.npm-global/bin", "\(h)/.bun/bin", "\(h)/.volta/bin", "\(h)/bin",
        ]
        switch self {
        case .claudeCode:
            dirs += ["\(h)/.claude/local"]
        case .codex:
            dirs += [
                "\(h)/.codex/packages/standalone/current/bin",
                // The Codex desktop app (part of ChatGPT.app) ships the CLI.
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin",
                "/Applications/Codex.app/Contents/Resources/codex-cli/bin",
            ]
        case .grok:
            dirs += ["\(h)/.grok/bin"]
        }
        return dirs.map { "\($0)/\(executable)" }
    }

    /// Where the tool keeps its settings (its presence means it is installed).
    fileprivate func configFolder(home: URL) -> URL {
        switch self {
        case .claudeCode: return home.appendingPathComponent(".claude")
        case .codex: return home.appendingPathComponent(".codex")
        case .grok: return home.appendingPathComponent(".grok")
        }
    }

    fileprivate func connectCommands(launcher: String) -> [(args: [String], mayFail: Bool)] {
        switch self {
        case .claudeCode:
            // `claude mcp add` refuses to replace an entry: remove it first.
            return [
                (["mcp", "remove", "--scope", "user", AgentTools.serverName], true),
                (["mcp", "add", "--scope", "user", AgentTools.serverName, "--", launcher], false),
            ]
        case .codex:
            return [(["mcp", "add", AgentTools.serverName, "--", launcher], false)]
        case .grok:
            return [(["mcp", "add", "--scope", "user", AgentTools.serverName, launcher], false)]
        }
    }

    fileprivate var disconnectArguments: [String] {
        switch self {
        case .claudeCode: return ["mcp", "remove", "--scope", "user", AgentTools.serverName]
        case .codex: return ["mcp", "remove", AgentTools.serverName]
        case .grok: return ["mcp", "remove", "--scope", "user", AgentTools.serverName]
        }
    }

    /// The command a person would type to connect, shown in the window.
    var manualCommand: String {
        let launcher = MCPLauncher.shellQuoted(MCPLauncher.url.path)
        return "\(executable) " + connectCommands(launcher: launcher).last!.args.joined(separator: " ")
    }
}

enum AgentToolStatus: Equatable {
    case notInstalled
    case notConnected
    case connected
    /// Configured, but the configured program no longer exists.
    case needsRepair
}

struct AgentToolState: Equatable {
    let tool: AgentTool
    let status: AgentToolStatus
    /// The tool's command-line program, nil if it could not be found.
    let cli: URL?
}

enum AgentTools {
    static let serverName = "excalidraw"

    /// Home folder whose AI tool settings are used (overridable in debug
    /// builds so tests never touch the real settings).
    static var home: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["EXCALIDRAW_AGENT_HOME"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }

    // MARK: Status (blocking; call off the main thread)

    static func state(of tool: AgentTool) -> AgentToolState {
        let cli = findCLI(tool)
        let installed = cli != nil
            || FileManager.default.fileExists(atPath: tool.configFolder(home: home).path)
        guard installed else { return AgentToolState(tool: tool, status: .notInstalled, cli: nil) }
        let status: AgentToolStatus
        switch configuredCommand(tool) {
        case nil:
            status = .notConnected
        case let command? where command.hasPrefix("/") && !FileManager.default.isExecutableFile(atPath: command):
            status = .needsRepair
        default:
            status = .connected
        }
        return AgentToolState(tool: tool, status: status, cli: cli)
    }

    static func allStates() -> [AgentToolState] {
        AgentTool.allCases.map(state(of:))
    }

    /// The `command` registered for our server in the tool's config, if any.
    static func configuredCommand(_ tool: AgentTool) -> String? {
        switch tool {
        case .claudeCode:
            let file = home.appendingPathComponent(".claude.json")
            guard let data = try? Data(contentsOf: file),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let servers = root["mcpServers"] as? [String: Any],
                  let server = servers[serverName] as? [String: Any]
            else { return nil }
            return server["command"] as? String ?? ""
        case .codex:
            return tomlServerCommand(home.appendingPathComponent(".codex/config.toml"))
        case .grok:
            return tomlServerCommand(home.appendingPathComponent(".grok/config.toml"))
        }
    }

    /// Reads `command` from the `[mcp_servers.excalidraw]` table; "" if the
    /// table exists without a readable command.
    private static func tomlServerCommand(_ file: URL) -> String? {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let headers = ["[mcp_servers.\(serverName)]", "[mcp_servers.\"\(serverName)\"]"]
        var inTable = false
        var found = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                inTable = headers.contains(line.replacingOccurrences(of: " ", with: ""))
                found = found || inTable
                continue
            }
            guard inTable, line.hasPrefix("command") else { continue }
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "command" else { continue }
            return tomlString(parts[1].trimmingCharacters(in: .whitespaces)) ?? ""
        }
        return found ? "" : nil
    }

    private static func tomlString(_ value: String) -> String? {
        if value.hasPrefix("'"), let end = value.dropFirst().firstIndex(of: "'") {
            return String(value[value.index(after: value.startIndex)..<end])
        }
        guard value.hasPrefix("\"") else { return nil }
        var result = ""
        var escaped = false
        for character in value.dropFirst() {
            if escaped {
                switch character {
                case "n": result.append("\n")
                case "t": result.append("\t")
                default: result.append(character)
                }
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == "\"" {
                return result
            } else {
                result.append(character)
            }
        }
        return nil
    }

    // MARK: Finding the command-line programs

    /// PATH of the user's login shell: apps opened from Finder get a minimal
    /// PATH without Homebrew, npm and friends.
    private static let shellPATH: String = {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let output = run(URL(fileURLWithPath: shell), ["-ilc", "printf '__PATH__%s__END__' \"$PATH\""], path: nil, timeout: 5, inToolHome: false)
        if let start = output.text.range(of: "__PATH__"),
           let end = output.text.range(of: "__END__", range: start.upperBound..<output.text.endIndex) {
            return String(output.text[start.upperBound..<end.lowerBound])
        }
        return ""
    }()

    /// PATH for running the tools: theirs may be scripts needing `node`.
    private static var searchPATH: String {
        var dirs = shellPATH.split(separator: ":").map(String.init)
        dirs += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        var seen = Set<String>()
        return dirs.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ":")
    }

    static func findCLI(_ tool: AgentTool) -> URL? {
        let fromPATH = searchPATH.split(separator: ":").map { "\($0)/\(tool.executable)" }
        for path in fromPATH + tool.knownLocations(home: home) where FileManager.default.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    // MARK: Connecting (blocking; call off the main thread)

    static func connect(_ tool: AgentTool) -> Result<AgentToolState, AgentFailure> {
        guard let cli = findCLI(tool) else {
            return .failure(AgentFailure(L10n.s(
                "\(tool.name)'s command-line program was not found.",
                "没有找到 \(tool.name) 的命令行程序。",
                "沒有找到 \(tool.name) 的命令列程式。"
            )))
        }
        MCPLauncher.install()
        for step in tool.connectCommands(launcher: MCPLauncher.url.path) {
            let output = run(cli, step.args, path: searchPATH, timeout: 60)
            if !output.ok && !step.mayFail {
                return .failure(AgentFailure(output.summary))
            }
        }
        let result = state(of: tool)
        guard result.status == .connected else {
            return .failure(AgentFailure(L10n.s(
                "\(tool.name) did not save the connection.",
                "\(tool.name) 没有保存这个连接。",
                "\(tool.name) 沒有儲存這個連線。"
            )))
        }
        return .success(result)
    }

    static func disconnect(_ tool: AgentTool) -> Result<AgentToolState, AgentFailure> {
        guard let cli = findCLI(tool) else {
            return .failure(AgentFailure(L10n.s(
                "\(tool.name)'s command-line program was not found.",
                "没有找到 \(tool.name) 的命令行程序。",
                "沒有找到 \(tool.name) 的命令列程式。"
            )))
        }
        let output = run(cli, tool.disconnectArguments, path: searchPATH, timeout: 60)
        let result = state(of: tool)
        guard result.status == .notConnected else {
            return .failure(AgentFailure(output.ok ? L10n.s("Still connected.", "仍然处于连接状态。", "仍然處於連線狀態。") : output.summary))
        }
        return .success(result)
    }

    // MARK: Running programs

    private struct Output {
        let ok: Bool
        let text: String

        /// The most useful line of an error, for showing in the window.
        var summary: String {
            let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !$0.hasPrefix("WARNING") }
            return lines.first(where: { $0.lowercased().contains("error") }) ?? lines.last ?? "exit code ≠ 0"
        }
    }

    private static func run(
        _ executable: URL,
        _ arguments: [String],
        path: String?,
        timeout: TimeInterval,
        inToolHome: Bool = true
    ) -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        if let path {
            environment["PATH"] = executable.deletingLastPathComponent().path + ":" + path
        }
        if inToolHome {
            environment["HOME"] = home.path
            process.currentDirectoryURL = home
        }
        environment["NO_COLOR"] = "1"
        process.environment = environment
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        var data = Data()
        let reader = DispatchQueue(label: "agent-tools.read")
        let readDone = DispatchSemaphore(value: 0)
        reader.async {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch {
            return Output(ok: false, text: error.localizedDescription)
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return Output(ok: false, text: "timed out: \(executable.lastPathComponent) \(arguments.joined(separator: " "))")
        }
        _ = readDone.wait(timeout: .now() + 2)
        let text = String(data: data, encoding: .utf8) ?? ""
        return Output(ok: process.terminationStatus == 0, text: text)
    }
}
