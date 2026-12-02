import AppKit
import Observation
import SwiftUI

struct ClaudeSession: Identifiable {
    enum State: Equatable {
        /// Started, waiting for its first prompt.
        case ready
        case working
        case needsYou(String)
        case done
        /// No word from it for a while: interrupted, or left open.
        case idle
    }

    let id: String
    var folder: URL?
    var state: State = .ready
    /// When the current or last turn started.
    var turnStartedAt = Date.now
    var lastEventAt = Date.now
    var turnDuration: TimeInterval?
    /// What it's doing right now, e.g. "npm test" or "Editing AppModel.swift".
    var activity: String?
    var activitySymbol = "sparkle"
    /// The last thing you asked it.
    var prompt: String?
    var title: String?
    /// Claude's last reply, when a turn ends.
    var reply: String?
    var permissionMode: String?
    var usage = TranscriptUsage()
    var transcriptPath: String?

    /// The `claude` process, its terminal tab, and the app that tab lives in.
    var pid: pid_t?
    var tty: String?
    var appBundleID: String?
    var appName: String?

    var name: String { folder?.lastPathComponent ?? "Claude" }

    var isWaitingOnYou: Bool {
        if case .needsYou = state { return true }
        return false
    }

    var isActive: Bool { state == .working || isWaitingOnYou }
}

/// A tool call waiting on you, held open in the notch until you answer.
struct PermissionRequest: Identifiable {
    let id: UUID
    let sessionID: String
    let toolName: String
    /// One line saying what it wants, e.g. "Run a command" or "Edit AppModel.swift".
    let summary: String
    /// The command, file, or address in full.
    let detail: String?
    let canAlwaysAllow: Bool
    let receivedAt = Date.now
    fileprivate let suggestions: Any?
    fileprivate let reply: HookReply
}

/// Every Claude Code agent on this Mac that Pier has heard from, what each is doing, and the
/// permission requests they're waiting on.
@MainActor
@Observable
final class ClaudeSessions {
    private(set) var sessions: [ClaudeSession] = []
    private(set) var requests: [PermissionRequest] = []
    private(set) var isConnected = ClaudeHook.isConnected
    /// Set when connecting fails, e.g. because the settings file isn't valid JSON.
    private(set) var connectionError: String?
    /// Set when typing into a terminal didn't happen, with why.
    var sendError: String?

    var playsSound = UserDefaults.standard.object(forKey: "claudePlaysSound") as? Bool ?? true {
        didSet { UserDefaults.standard.set(playsSound, forKey: "claudePlaysSound") }
    }
    /// Drop the panel out of the notch when an agent asks for permission.
    var opensForPermission = UserDefaults.standard.object(forKey: "claudeOpensForPermission") as? Bool ?? true {
        didSet { UserDefaults.standard.set(opensForPermission, forKey: "claudeOpensForPermission") }
    }
    /// Commands one click away on every session, typed into its terminal.
    var quickCommands = UserDefaults.standard.stringArray(forKey: "claudeQuickCommands") ?? ["/code-review", "/simplify", "/compact"] {
        didSet { UserDefaults.standard.set(quickCommands, forKey: "claudeQuickCommands") }
    }
    /// Where new agents open: Terminal or iTerm.
    var launcherID = UserDefaults.standard.string(forKey: "claudeLauncher") ?? TerminalControl.launchers.first?.id ?? TerminalControl.terminal {
        didSet { UserDefaults.standard.set(launcherID, forKey: "claudeLauncher") }
    }
    /// Folders agents have run in lately, newest first.
    private(set) var recentFolders: [URL] = (UserDefaults.standard.stringArray(forKey: "claudeRecentFolders") ?? [])
        .map { URL(fileURLWithPath: $0) } {
        didSet { UserDefaults.standard.set(recentFolders.map(\.path), forKey: "claudeRecentFolders") }
    }

    /// Called when something needs you right away, to bring the panel up.
    @ObservationIgnored var onAttention: (() -> Void)?

    @ObservationIgnored private let activities: LiveActivities
    @ObservationIgnored private var server: HookServer?
    @ObservationIgnored private var pruneTimer: Timer?
    @ObservationIgnored private let transcripts = TranscriptReader()
    @ObservationIgnored private var lastUsageRead: [String: Date] = [:]

    /// A turn this long has probably sent you elsewhere, so its end is worth a sound.
    private static let soundAfter: TimeInterval = 30
    private static let idleAfter: TimeInterval = 15 * 60
    private static let forgetAfter: TimeInterval = 3 * 60 * 60
    static let tint = Color(red: 0.85, green: 0.47, blue: 0.34)

    init(activities: LiveActivities) {
        self.activities = activities
    }

    func start() {
        // A Pier that moved, or hooks from an older Pier, get brought up to date.
        if ClaudeHook.needsRefresh {
            ClaudeHook.connect()
            isConnected = ClaudeHook.isConnected
        }
        let server = HookServer(handler: { [weak self] event, reply in
            self?.handle(event, reply: reply)
        }, onHangUp: { [weak self] id in
            self?.hookWentAway(id)
        })
        server.start()
        self.server = server
        let timer = Timer(timeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pruneTimer = timer
    }

    // MARK: - Reading

    /// The session most worth showing beside the notch: one that needs you, else the longest at work.
    var featured: ClaudeSession? {
        sessions.first(where: \.isWaitingOnYou)
            ?? sessions.filter { $0.state == .working }.min { $0.turnStartedAt < $1.turnStartedAt }
    }

    var activeCount: Int { sessions.count(where: \.isActive) }
    var workingCount: Int { sessions.count { $0.state == .working } }
    var waitingCount: Int { sessions.count(where: \.isWaitingOnYou) }

    func session(_ id: String) -> ClaudeSession? { sessions.first { $0.id == id } }
    func requests(for session: ClaudeSession) -> [PermissionRequest] { requests.filter { $0.sessionID == session.id } }

    // MARK: - Connecting

    func connect() {
        connectionError = ClaudeHook.connect() ? nil : "Couldn't read ~/.claude/settings.json, so Pier left it alone."
        isConnected = ClaudeHook.isConnected
    }

    func disconnect() {
        ClaudeHook.disconnect()
        isConnected = ClaudeHook.isConnected
        for request in requests { request.reply.send(nil) }
        requests = []
        sessions = []
    }

    func forget(_ session: ClaudeSession) {
        for request in requests(for: session) { request.reply.send(nil) }
        requests.removeAll { $0.sessionID == session.id }
        sessions.removeAll { $0.id == session.id }
    }

    // MARK: - Acting

    func answer(_ request: PermissionRequest, _ answer: PermissionAnswer) {
        request.reply.send(answer.output(suggestions: request.suggestions))
        requests.removeAll { $0.id == request.id }
        guard var session = session(request.sessionID) else { return }
        if requests(for: session).isEmpty {
            session.state = answer == .askInTerminal ? .needsYou("Asking in the terminal") : .working
        }
        store(session)
        if answer == .askInTerminal { reveal(session) }
    }

    func reveal(_ session: ClaudeSession) {
        Task { await TerminalControl.reveal(session) }
    }

    func send(_ text: String, to session: ClaudeSession) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task { report(await TerminalControl.send(text, to: session), session: session) }
    }

    func interrupt(_ session: ClaudeSession) {
        Task { report(await TerminalControl.interrupt(session), session: session) }
    }

    func startAgent(in folder: URL) {
        remember(folder)
        let launcher = launcherID
        Task { await TerminalControl.startAgent(in: folder, using: launcher) }
    }

    func chooseFolderAndStartAgent() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Start Agent"
        panel.message = "Choose a folder for Claude Code to work in."
        NSApp.activate()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        startAgent(in: folder)
    }

    private func report(_ result: TerminalControl.SendResult, session: ClaudeSession) {
        switch result {
        case .sent: sendError = nil
        case .needsPermission: sendError = "Allow Pier in Accessibility to type into terminals."
        case .notFound: sendError = "Couldn't bring up \(session.name)'s terminal."
        }
    }

    // MARK: - Hook events

    func handle(_ event: [String: Any], reply: HookReply? = nil) {
        guard let name = event["hook_event_name"] as? String else { reply?.send(nil); return }
        let id = event["session_id"] as? String ?? event["cwd"] as? String ?? "claude"
        let now = Date.now
        if name == "SessionEnd" {
            if let session = session(id) { forget(session) }
            return
        }

        var session = session(id) ?? ClaudeSession(id: id)
        session.lastEventAt = now
        if let cwd = event["cwd"] as? String {
            session.folder = URL(fileURLWithPath: cwd)
            if self.session(id) == nil { remember(session.folder!) }
        }
        if let path = event["transcript_path"] as? String { session.transcriptPath = path }
        if let mode = event["permission_mode"] as? String { session.permissionMode = mode }
        if let title = event["session_title"] as? String, !title.isEmpty { session.title = title }
        if let pid = event["pier_pid"] as? Int, session.pid != pid_t(pid) {
            session.pid = pid_t(pid)
            session.tty = event["pier_tty"] as? String
            if let app = ProcessTree.owningApp(of: pid_t(pid)) {
                session.appBundleID = app.bundleIdentifier
                session.appName = app.localizedName
            }
        }

        switch name {
        case "SessionStart":
            if session.state == .idle || session.state == .done { session.state = .ready }
            if let model = event["model"] as? String { session.usage.model = model }
        case "UserPromptSubmit":
            session.state = .working
            session.turnStartedAt = now
            session.turnDuration = nil
            session.reply = nil
            session.activity = nil
            if let prompt = event["prompt"] as? String { session.prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines) }
        case "PreToolUse":
            if !session.isActive { session.turnStartedAt = now }
            if requests(for: session).isEmpty { session.state = .working }
            let (symbol, text) = Self.describe(tool: event["tool_name"] as? String ?? "", input: event["tool_input"] as? [String: Any] ?? [:])
            session.activity = text
            session.activitySymbol = symbol
        case "PostToolUse":
            // A tool ran, so a question asked in the terminal, if any, has been answered.
            if requests(for: session).isEmpty { session.state = .working }
        case "PermissionRequest":
            if let reply { receive(event, reply: reply, session: &session) }
        case "Notification":
            let message = event["message"] as? String ?? "Claude needs you"
            let type = event["notification_type"] as? String
            // Waiting at the prompt after a finished turn is not news, and a question already in
            // the notch doesn't need saying twice.
            guard type != "idle_prompt", !message.localizedCaseInsensitiveContains("waiting for your input"),
                  !(type == "permission_prompt" && !requests(for: session).isEmpty),
                  type == nil || ["permission_prompt", "agent_needs_input", "elicitation_dialog", "elicitation_url_dialog"].contains(type!)
            else { break }
            session.state = .needsYou(message)
            activities.show(LiveActivity(symbol: "hand.raised.fill", text: "\(session.name) needs you", tint: .orange,
                                         spoken: "Claude in \(session.name): \(message)"), for: 6)
        case "Stop":
            let duration = now.timeIntervalSince(session.turnStartedAt)
            session.state = .done
            session.turnDuration = duration
            session.activity = nil
            if let reply = event["last_assistant_message"] as? String, !reply.isEmpty { session.reply = reply }
            activities.show(LiveActivity(symbol: "checkmark.circle.fill", text: "\(session.name) done", tint: .green,
                                         spoken: "Claude finished in \(session.name)"), for: 6)
            if playsSound, duration >= Self.soundAfter { NSSound(named: "Glass")?.play() }
        default:
            break
        }

        store(session)
        refreshUsage(of: session, force: name == "Stop" || name == "SessionStart")
    }

    private func receive(_ event: [String: Any], reply: HookReply, session: inout ClaudeSession) {
        let tool = event["tool_name"] as? String ?? "a tool"
        // Questions and plans need a written answer, which belongs in the terminal.
        guard reply.isWaiting, !["AskUserQuestion", "ExitPlanMode"].contains(tool) else {
            reply.send(nil)
            session.state = .needsYou(tool == "ExitPlanMode" ? "Has a plan for you to review" : "Has a question for you")
            return
        }
        let input = event["tool_input"] as? [String: Any] ?? [:]
        let (summary, detail) = Self.ask(tool: tool, input: input)
        let suggestions = event["permission_suggestions"]
        let request = PermissionRequest(id: reply.id, sessionID: session.id, toolName: tool, summary: summary, detail: detail,
                                        canAlwaysAllow: !((suggestions as? [Any])?.isEmpty ?? true),
                                        suggestions: suggestions, reply: reply)
        requests.append(request)
        session.state = .needsYou(summary)
        activities.show(LiveActivity(symbol: "hand.raised.fill", text: "\(session.name): allow?", tint: .orange,
                                     spoken: "Claude in \(session.name) asks: \(summary)"), for: 6)
        if opensForPermission { onAttention?() }
    }

    private func hookWentAway(_ id: UUID) {
        guard let request = requests.first(where: { $0.id == id }) else { return }
        requests.removeAll { $0.id == id }
        // Answered in the terminal, or Claude Code stopped waiting and asks there instead.
        if var session = session(request.sessionID), requests(for: session).isEmpty {
            session.state = .working
            store(session)
        }
    }

    private func store(_ session: ClaudeSession) {
        if let index = sessions.firstIndex(where: { $0.id == session.id }) {
            sessions[index] = session
        } else {
            sessions.insert(session, at: 0)
        }
    }

    private func remember(_ folder: URL) {
        recentFolders = Array(([folder] + recentFolders.filter { $0.path != folder.path }).prefix(6))
    }

    private func refreshUsage(of session: ClaudeSession, force: Bool) {
        guard let path = session.transcriptPath else { return }
        if !force, let last = lastUsageRead[session.id], Date.now.timeIntervalSince(last) < 3 { return }
        lastUsageRead[session.id] = .now
        let id = session.id
        Task {
            guard let usage = await transcripts.usage(at: path), var current = self.session(id) else { return }
            if usage.model == nil { current.usage.contextTokens = usage.contextTokens; current.usage.outputTokens = usage.outputTokens }
            else { current.usage = usage }
            if current.usage != self.session(id)?.usage { store(current) }
        }
    }

    private func prune() {
        let now = Date.now
        for session in sessions {
            // A hook still waiting on an answer is proof enough the session is there.
            guard !requests(for: session).contains(where: \.reply.isWaiting) else { continue }
            let gone = session.pid.map { !ProcessTree.isAlive($0) } ?? false
            if gone || now.timeIntervalSince(session.lastEventAt) > Self.forgetAfter {
                forget(session)
                if let path = session.transcriptPath { Task { await transcripts.forget(path) } }
            }
        }
        for index in sessions.indices where sessions[index].isActive && requests(for: sessions[index]).isEmpty
            && now.timeIntervalSince(sessions[index].lastEventAt) > Self.idleAfter {
            sessions[index].state = .idle
        }
    }

    // MARK: - Describing tool calls

    private static func fileName(_ input: [String: Any]) -> String? {
        (input["file_path"] as? String ?? input["notebook_path"] as? String ?? input["path"] as? String)
            .map { URL(fileURLWithPath: $0).lastPathComponent }
    }

    private static func firstLine(_ string: String?, limit: Int = 80) -> String? {
        guard let line = string?.split(whereSeparator: \.isNewline).first.map(String.init) else { return nil }
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    /// A symbol and a few words for what a tool call is doing.
    static func describe(tool: String, input: [String: Any]) -> (symbol: String, text: String) {
        switch tool {
        case "Bash": return ("terminal", firstLine(input["command"] as? String) ?? "Running a command")
        case "Edit", "MultiEdit": return ("pencil", "Editing \(fileName(input) ?? "a file")")
        case "Write": return ("doc.badge.plus", "Writing \(fileName(input) ?? "a file")")
        case "NotebookEdit": return ("pencil", "Editing \(fileName(input) ?? "a notebook")")
        case "Read": return ("doc.text", "Reading \(fileName(input) ?? "a file")")
        case "Grep", "Glob": return ("magnifyingglass", "Searching \(firstLine(input["pattern"] as? String, limit: 40) ?? "files")")
        case "WebFetch":
            let host = (input["url"] as? String).flatMap { URL(string: $0)?.host() }
            return ("globe", "Reading \(host ?? "a web page")")
        case "WebSearch": return ("globe", "Searching the web for \(firstLine(input["query"] as? String, limit: 40) ?? "something")")
        case "Task", "Agent": return ("person.2", firstLine(input["description"] as? String) ?? "Running a subagent")
        case "TodoWrite": return ("checklist", "Updating its to-do list")
        default:
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
                return ("puzzlepiece.extension", parts.dropFirst().joined(separator: " "))
            }
            return ("sparkle", tool)
        }
    }

    /// What a permission request is asking, and the full command, file, or address it's about.
    static func ask(tool: String, input: [String: Any]) -> (summary: String, detail: String?) {
        switch tool {
        case "Bash": return ("Run a command", input["command"] as? String)
        case "Edit", "MultiEdit", "NotebookEdit": return ("Edit \(fileName(input) ?? "a file")", input["file_path"] as? String ?? input["notebook_path"] as? String)
        case "Write": return ("Create \(fileName(input) ?? "a file")", input["file_path"] as? String)
        case "Read": return ("Read \(fileName(input) ?? "a file")", input["file_path"] as? String)
        case "WebFetch": return ("Open a web page", input["url"] as? String)
        case "WebSearch": return ("Search the web", input["query"] as? String)
        default:
            let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
            let json = data.map { String(decoding: $0, as: UTF8.self) }
            return ("Use \(describe(tool: tool, input: [:]).text)", json.map { $0.count > 600 ? String($0.prefix(600)) + "…" : $0 })
        }
    }

    // MARK: - Development

    /// Made-up sessions for screenshots: one at work, one asking, one done.
    static func sample(into sessions: ClaudeSessions) {
        func event(_ name: String, _ id: String, _ extra: [String: Any] = [:]) -> [String: Any] {
            ["hook_event_name": name, "session_id": id, "cwd": "/Users/pier/Projects/\(id)"].merging(extra) { $1 }
        }
        sessions.handle(event("UserPromptSubmit", "pier", ["prompt": "Add a control panel for my agents to the notch"]))
        sessions.handle(event("PreToolUse", "pier", ["tool_name": "Edit", "tool_input": ["file_path": "/x/AgentsSection.swift"]]))
        sessions.handle(event("UserPromptSubmit", "website", ["prompt": "Fix the broken links on the pricing page"]))
        sessions.handle(event("Stop", "website", ["last_assistant_message": "Fixed 4 broken links on the pricing page and added a test that checks every link."]))
        sessions.handle(event("UserPromptSubmit", "api", ["prompt": "Run the test suite and fix what fails"]))
        sessions.handle(event("Notification", "api", ["message": "Claude needs your permission to use Bash", "notification_type": "permission_prompt"]))
    }
}
