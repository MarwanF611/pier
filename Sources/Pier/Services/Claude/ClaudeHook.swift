import Darwin
import Foundation

/// Claude Code runs Pier's own binary as a hook (`Pier --claude-hook`) for each event in a
/// session. That process reads the event from standard input, notes which `claude` process and
/// terminal it came from, and passes it to the running Pier over `HookChannel`. For a
/// permission request it waits for your answer in the notch and prints it for Claude Code.
/// If Pier isn't running, it exits at once and Claude Code carries on as if it weren't there.
enum ClaudeHook {
    static let argument = "--claude-hook"

    /// The events Pier listens to, the matcher each needs, and how long Claude Code waits.
    static let events: [(name: String, matcher: String?, timeout: Int)] = [
        ("SessionStart", nil, 5),
        ("UserPromptSubmit", nil, 5),
        ("PreToolUse", "*", 5),
        ("PostToolUse", "*", 5),
        // Waits while the question is in the notch. Past this, the terminal asks instead.
        ("PermissionRequest", "*", 600),
        ("Notification", nil, 5),
        ("Stop", nil, 5),
        ("SessionEnd", nil, 5),
    ]

    // MARK: - The hook process

    static func run() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard var event = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any],
              let name = event["hook_event_name"] as? String else { return }

        // Hooks run in a session of their own, without a terminal. The nearest process above
        // with one is `claude`, in the tab you'd want to jump to.
        let lineage = ProcessTree.lineage(from: getppid())
        let claude = lineage.first { $0.tty != nil }
            ?? lineage.first { $0.name.localizedCaseInsensitiveContains("claude") }
            ?? lineage.dropFirst().first
        if let claude {
            event["pier_pid"] = Int(claude.pid)
            if let tty = claude.tty { event["pier_tty"] = tty }
        }

        guard var address = HookChannel.address(),
              let line = try? JSONSerialization.data(withJSONObject: event) else { return }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }
        HookChannel.noSigPipe(fd)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0, HookChannel.writeAll(line + Data("\n".utf8), to: fd) else { return }
        guard name == "PermissionRequest" else { return }

        // Blocks until you answer in the notch. Nothing back means "ask in the terminal".
        if let answer = HookChannel.readLine(from: fd), !answer.isEmpty {
            FileHandle.standardOutput.write(answer)
        }
    }

    // MARK: - Hooks in Claude Code's settings

    static let settingsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".claude/settings.json")

    /// Exits cleanly when Pier has been moved or deleted, so Claude Code never shows a hook error.
    private static var command: String {
        let path = Bundle.main.executablePath ?? "/Applications/Pier.app/Contents/MacOS/Pier"
        let quoted = "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "[ -x \(quoted) ] && \(quoted) \(argument) || true"
    }

    private static func isPier(_ group: Any) -> Bool {
        let hooks = (group as? [String: Any])?["hooks"] as? [[String: Any]] ?? []
        return hooks.contains { ($0["command"] as? String)?.contains(argument) == true }
    }

    private static func pierGroup(_ groups: Any?) -> [String: Any]? {
        (groups as? [Any])?.first(where: isPier) as? [String: Any]
    }

    private static func readSettings() -> [String: Any]? {
        guard let data = try? Data(contentsOf: settingsURL) else { return [:] }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Pier's hooks are in place for every event, pointing at this copy of Pier.
    static var isConnected: Bool {
        guard let hooks = readSettings()?["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            guard let group = pierGroup(hooks[event.name]),
                  let hook = (group["hooks"] as? [[String: Any]])?.first else { return false }
            return hook["command"] as? String == command && hook["timeout"] as? Int == event.timeout
        }
    }

    /// Pier's hooks are there but out of date: set up by an older version of this copy of Pier,
    /// or by a copy that has since been deleted. Hooks belonging to another copy that still
    /// exists (say, the installed app while a development build runs) are left to that copy.
    static var needsRefresh: Bool {
        guard !isConnected, let hooks = readSettings()?["hooks"] as? [String: Any] else { return false }
        let commands = hooks.values.compactMap { pierGroup($0) }
            .flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            .compactMap { $0["command"] as? String }
        return !commands.isEmpty && commands.allSatisfy { existing in
            guard existing != command else { return true }
            // "[ -x '/path/to/Pier' ] && ..." → "/path/to/Pier"
            guard let start = existing.firstIndex(of: "'"),
                  let end = existing[existing.index(after: start)...].firstIndex(of: "'") else { return false }
            return !FileManager.default.isExecutableFile(atPath: String(existing[existing.index(after: start)..<end]))
        }
    }

    /// Adds Pier's hooks next to any the user already has. Returns false if the settings file
    /// couldn't be read as JSON, in which case it is left alone.
    @discardableResult
    static func connect() -> Bool {
        update { hooks in
            for (name, value) in hooks {
                guard let groups = value as? [Any] else { continue }
                let kept = groups.filter { !isPier($0) }
                hooks[name] = kept.isEmpty ? nil : kept
            }
            for event in events {
                var groups = hooks[event.name] as? [Any] ?? []
                var group: [String: Any] = ["hooks": [["type": "command", "command": command, "timeout": event.timeout]]]
                if let matcher = event.matcher { group["matcher"] = matcher }
                groups.append(group)
                hooks[event.name] = groups
            }
        }
    }

    @discardableResult
    static func disconnect() -> Bool {
        update { hooks in
            for (name, value) in hooks {
                guard let groups = value as? [Any] else { continue }
                let kept = groups.filter { !isPier($0) }
                hooks[name] = kept.isEmpty ? nil : kept
            }
        }
    }

    private static func update(_ change: (inout [String: Any]) -> Void) -> Bool {
        guard var settings = readSettings() else { return false }
        // Keep a copy of the file as it was before Pier first touched it.
        let backup = settingsURL.appendingPathExtension("before-pier")
        if FileManager.default.fileExists(atPath: settingsURL.path), !FileManager.default.fileExists(atPath: backup.path) {
            try? FileManager.default.copyItem(at: settingsURL, to: backup)
        }
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        change(&hooks)
        settings["hooks"] = hooks.isEmpty ? nil : hooks
        guard let data = try? JSONSerialization.data(withJSONObject: settings,
                                                     options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return false }
        try? FileManager.default.createDirectory(at: settingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: settingsURL, options: .atomic)) != nil
    }
}

/// Your answer to a permission request, as Claude Code's PermissionRequest hook reads it.
enum PermissionAnswer {
    case allow
    /// Allow, and add the rule Claude Code suggested so it doesn't ask again.
    case allowAlways
    case deny
    /// Say nothing, so the terminal asks as usual.
    case askInTerminal

    func output(suggestions: Any?) -> Data? {
        var decision: [String: Any]
        switch self {
        case .allow:
            decision = ["behavior": "allow"]
        case .allowAlways:
            decision = ["behavior": "allow"]
            if let suggestions = suggestions as? [Any], !suggestions.isEmpty { decision["updatedPermissions"] = suggestions }
        case .deny:
            decision = ["behavior": "deny", "message": "The user denied this from Pier."]
        case .askInTerminal:
            return nil
        }
        let output: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
        return try? JSONSerialization.data(withJSONObject: output)
    }
}
