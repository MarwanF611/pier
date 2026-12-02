import SwiftUI

/// Beside the closed notch while agents work: a turning sparkle and how long the longest has
/// been at it, or a raised hand when one is waiting on you. "+2" counts the others.
struct ClaudeEar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var session: ClaudeSession
    var others: Int

    var body: some View {
        HStack(spacing: 5) {
            if session.isWaitingOnYou {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                Text("Needs you")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Image(systemName: "sparkle")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(ClaudeSessions.tint)
                    .symbolEffect(.rotate.byLayer, options: .repeating, isActive: !reduceMotion)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(context.date.timeIntervalSince(session.turnStartedAt).clock)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }
            if others > 0 {
                Text("+\(others)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 4)
                    .frame(height: 15)
                    .background(.white.opacity(0.15), in: .capsule)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((session.isWaitingOnYou ? "Claude needs you in \(session.name)" : "Claude is working in \(session.name)")
            + (others > 0 ? ", and \(others) more agents" : ""))
    }
}

/// The control panel for every Claude Code agent on this Mac.
struct AgentsSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let claude = model.claude
        SectionCard(title: "Agents") {
            HStack(spacing: 8) {
                if !claude.sessions.isEmpty {
                    Text(summary(claude))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                if claude.isConnected { NewAgentButton() }
            }
        } content: {
            if claude.isConnected || !claude.sessions.isEmpty || !claude.requests.isEmpty {
                ConnectedAgents()
            } else {
                ConnectPrompt()
            }
        }
    }

    private func summary(_ claude: ClaudeSessions) -> String {
        var parts: [String] = []
        if claude.waitingCount > 0 { parts.append("\(claude.waitingCount) need\(claude.waitingCount == 1 ? "s" : "") you") }
        if claude.workingCount > 0 { parts.append("\(claude.workingCount) working") }
        let tokens = claude.sessions.reduce(0) { $0 + $1.usage.outputTokens }
        if tokens > 0 { parts.append("\(tokens.tokens) written") }
        return parts.isEmpty ? "\(claude.sessions.count) open" : parts.joined(separator: " · ")
    }
}

private struct ConnectPrompt: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let claude = model.claude
        VStack(alignment: .leading, spacing: 10) {
            Text("See every Claude Code agent from the notch: what each is doing, how far along it is, and when it needs you. Allow or deny its requests right here, without finding the right terminal.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Text("Connecting adds hooks to ~/.claude/settings.json. Your other settings stay as they are, and a copy of the file is kept next to it. When Pier isn't running, the hooks do nothing.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = claude.connectionError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button("Connect Claude Code") { claude.connect() }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
        }
    }
}

private struct ConnectedAgents: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: String?

    var body: some View {
        @Bindable var claude = model.claude
        VStack(alignment: .leading, spacing: 8) {
            ForEach(claude.requests) { request in
                PermissionCard(request: request, session: claude.session(request.sessionID))
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity), removal: .opacity))
            }

            if claude.sessions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No agents running. Start Claude Code in a terminal and it shows up here, or start one from here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Agents that were already running appear after your next message to them.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 2) {
                    ForEach(claude.sessions) { session in
                        AgentRow(session: session, isExpanded: expanded == session.id) {
                            withAnimation(.snappy(duration: 0.25)) { expanded = expanded == session.id ? nil : session.id }
                        }
                    }
                }
            }

            if let error = claude.sendError {
                HStack(spacing: 6) {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    if !TerminalControl.canType {
                        Button("Open Settings") { TerminalControl.requestTypingPermission() }
                            .buttonStyle(.glass)
                            .controlSize(.mini)
                    }
                    Spacer()
                    IconButton(symbol: "xmark", label: "Dismiss", size: 9) { claude.sendError = nil }
                }
            }

            Divider().opacity(0.5)
            HStack(spacing: 14) {
                Toggle("Open for permission requests", isOn: $claude.opensForPermission)
                Toggle("Sound when a long task finishes", isOn: $claude.playsSound)
                Spacer()
                if claude.isConnected {
                    Button("Disconnect") { claude.disconnect() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                } else {
                    Button("Connect") { claude.connect() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
            .toggleStyle(.checkbox)
            .font(.caption)
        }
        .animation(.snappy(duration: 0.3), value: claude.requests.map(\.id))
    }
}

/// A tool call waiting on you, with the command or file in full so you know what you're allowing.
private struct PermissionCard: View {
    @Environment(AppModel.self) private var model
    var request: PermissionRequest
    var session: ClaudeSession?

    var body: some View {
        let claude = model.claude
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 0) {
                    Text(request.summary)
                        .font(.callout.weight(.semibold))
                    Text("\(session?.name ?? "An agent") · \(request.toolName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(request.receivedAt.compactAge)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }

            if let detail = request.detail, !detail.isEmpty {
                ScrollView(.vertical) {
                    Text(detail)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 96)
                .fixedSize(horizontal: false, vertical: true)
                .padding(8)
                .background(.black.opacity(0.35), in: .rect(cornerRadius: 8))
            }

            HStack(spacing: 6) {
                Button("Answer in Terminal") { claude.answer(request, .askInTerminal) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("Hand the question back to \(session?.appName ?? "the terminal") and bring it forward")
                Spacer()
                Button("Deny") { claude.answer(request, .deny) }
                    .buttonStyle(.glass)
                if request.canAlwaysAllow {
                    Button("Always Allow") { claude.answer(request, .allowAlways) }
                        .buttonStyle(.glass)
                        .help("Allow, and don't ask again for this in this project")
                }
                Button("Allow") { claude.answer(request, .allow) }
                    .buttonStyle(.borderedProminent)
                    .tint(ClaudeSessions.tint)
            }
            .controlSize(.small)
        }
        .padding(10)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.orange.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session?.name ?? "An agent") asks: \(request.summary)")
    }
}

/// One agent: what it's doing at a glance, and on click its last prompt and reply, quick
/// commands, and a field to message it.
private struct AgentRow: View {
    @Environment(AppModel.self) private var model
    var session: ClaudeSession
    var isExpanded: Bool
    var toggle: () -> Void
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                symbol.frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(session.title ?? session.name)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        if session.title != nil {
                            Text(session.name).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
                        }
                        if let mode = modeBadge {
                            Text(mode)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .frame(height: 15)
                                .background(.primary.opacity(0.08), in: .capsule)
                        }
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(detail(at: context.date))
                            .font(.caption)
                            .foregroundStyle(session.isWaitingOnYou ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if isHovered || isExpanded {
                    actions
                } else {
                    usage
                }
            }
            .frame(minHeight: 40)
            .contentShape(.rect)
            .onTapGesture(perform: toggle)

            if isExpanded {
                AgentDetail(session: session)
                    .padding(.leading, 30)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, isExpanded ? 6 : 0)
        .background(.primary.opacity(isExpanded ? 0.05 : isHovered ? 0.035 : 0), in: .rect(cornerRadius: 10))
        .onHover { isHovered = $0 }
        .contextMenu { AgentMenuItems(session: session) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show Terminal") { model.claude.reveal(session) }
    }

    private var modeBadge: String? {
        switch session.permissionMode {
        case "plan": "Plan"
        case "acceptEdits": "Accept edits"
        case "auto": "Auto"
        case "bypassPermissions": "Bypass"
        case "dontAsk": "Don't ask"
        default: nil
        }
    }

    @ViewBuilder private var usage: some View {
        VStack(alignment: .trailing, spacing: 1) {
            if let model = session.usage.model {
                Text(Self.modelName(model)).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            if session.usage.contextTokens > 0 {
                Text("\(session.usage.contextTokens.tokens) context")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
        }
        .lineLimit(1)
    }

    private var actions: some View {
        let claude = model.claude
        return HStack(spacing: 0) {
            if session.state == .working {
                IconButton(symbol: "stop.circle", label: "Interrupt (Esc)") { claude.interrupt(session) }
            }
            IconButton(symbol: "arrow.up.forward.app", label: "Show in \(session.appName ?? "Terminal")") { claude.reveal(session) }
            Menu {
                AgentMenuItems(session: session)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 28, height: 28)
                    .contentShape(.circle)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
        }
    }

    @ViewBuilder private var symbol: some View {
        switch session.state {
        case .working:
            Image(systemName: session.activitySymbol == "sparkle" ? "sparkle" : session.activitySymbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(ClaudeSessions.tint)
                .symbolEffect(.pulse, options: .repeating)
                .contentTransition(.symbolEffect(.replace))
        case .needsYou:
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .ready:
            Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        case .idle:
            Image(systemName: "moon.zzz").foregroundStyle(.secondary)
        }
    }

    private func detail(at now: Date) -> String {
        switch session.state {
        case .working:
            return "\(now.timeIntervalSince(session.turnStartedAt).clock) · \(session.activity ?? session.prompt ?? "Thinking")"
        case .needsYou(let message):
            return message
        case .done:
            let when = session.lastEventAt.compactAge == "now" ? "just now" : session.lastEventAt.compactAge + " ago"
            let took = session.turnDuration.map { " · took \($0.compactDuration == "0m" ? $0.clock : $0.compactDuration)" } ?? ""
            return "Done \(when)\(took)"
        case .ready:
            return "Ready in \(session.appName ?? "the terminal")"
        case .idle:
            return "Quiet since \(session.lastEventAt.formatted(date: .omitted, time: .shortened))"
        }
    }

    static func modelName(_ id: String) -> String {
        // "claude-opus-5-5" → "Opus 5.5"; anything else as it is.
        let parts = id.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
        guard let family = parts.first, family.allSatisfy(\.isLetter) else { return id }
        let version = parts.dropFirst().prefix { $0.count <= 2 && $0.allSatisfy(\.isNumber) }
        return family.capitalized + (version.isEmpty ? "" : " " + version.joined(separator: "."))
    }
}

private struct AgentDetail: View {
    @Environment(AppModel.self) private var model
    var session: ClaudeSession
    @State private var message = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        let claude = model.claude
        VStack(alignment: .leading, spacing: 8) {
            if let prompt = session.prompt {
                labeled("You asked", prompt, lines: 2)
            }
            if let reply = session.reply {
                labeled("Claude said", reply, lines: 4)
            }
            HStack(spacing: 10) {
                if let model = session.usage.model { stat("cpu", AgentRow.modelName(model)) }
                if session.usage.contextTokens > 0 { stat("square.stack.3d.up", "\(session.usage.contextTokens.tokens) in context") }
                if session.usage.outputTokens > 0 { stat("text.alignleft", "\(session.usage.outputTokens.tokens) written") }
                if let app = session.appName { stat("macwindow", app) }
            }

            HStack(spacing: 6) {
                ForEach(claude.quickCommands, id: \.self) { command in
                    Button(command) { claude.send(command, to: session) }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                        .font(.caption.monospaced())
                        .help("Type \(command) into \(session.name)'s terminal")
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                TextField("Message \(session.name)…", text: $message)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($isTyping)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(.primary.opacity(0.07), in: .capsule)
                    .onSubmit(send)
                    .onChange(of: isTyping) { if isTyping { model.dock.isHeldOpen = true } }
                    .onExitCommand { isTyping = false; model.dock.closeHeld() }
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .tint(ClaudeSessions.tint)
                .disabled(message.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send")
            }
        }
    }

    private func send() {
        let text = message
        message = ""
        isTyping = false
        model.dock.closeHeld()
        model.claude.send(text, to: session)
    }

    private func labeled(_ label: String, _ text: String, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            Text(text)
                .font(.caption)
                .lineLimit(lines)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stat(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

/// An agent's menu: its terminal, its folder, quick commands, and forgetting it.
private struct AgentMenuItems: View {
    @Environment(AppModel.self) private var model
    var session: ClaudeSession

    var body: some View {
        let claude = model.claude
        Button("Show in \(session.appName ?? "Terminal")") { claude.reveal(session) }
        if session.state == .working {
            Button("Interrupt") { claude.interrupt(session) }
        }
        if !claude.quickCommands.isEmpty {
            Section("Send") {
                ForEach(claude.quickCommands, id: \.self) { command in
                    Button(command) { claude.send(command, to: session) }
                }
            }
        }
        Divider()
        if let folder = session.folder {
            Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            Button("Start Another Agent Here") { claude.startAgent(in: folder) }
        }
        Button("Forget") { claude.forget(session) }
    }
}

/// "+" in the Agents header: start `claude` in a recent folder or one you pick.
private struct NewAgentButton: View {
    var body: some View {
        Menu {
            NewAgentMenuItems()
        } label: {
            Label("New Agent", systemImage: "plus")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(.primary.opacity(0.08), in: .capsule)
                .contentShape(.capsule)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

/// The New Agent submenu in the menu bar item.
struct NewAgentMenu: View {
    var body: some View {
        Menu("New Agent") { NewAgentMenuItems() }
    }
}

private struct NewAgentMenuItems: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var claude = model.claude
        if !claude.recentFolders.isEmpty {
            Section("Recent") {
                ForEach(claude.recentFolders, id: \.path) { folder in
                    Button(folder.lastPathComponent) { claude.startAgent(in: folder) }
                }
            }
        }
        Button("Choose Folder…") { claude.chooseFolderAndStartAgent() }
        let launchers = TerminalControl.launchers
        if launchers.count > 1 {
            Divider()
            Picker("Open In", selection: $claude.launcherID) {
                ForEach(launchers, id: \.id) { Text($0.name).tag($0.id) }
            }
        }
    }
}

extension Int {
    /// "840", "12.4k", "1.2M": token counts short enough for a list row.
    var tokens: String {
        switch self {
        case ..<1000: "\(self)"
        case ..<100_000: (Double(self) / 1000).formatted(.number.precision(.fractionLength(0...1))) + "k"
        case ..<1_000_000: "\(self / 1000)k"
        default: (Double(self) / 1_000_000).formatted(.number.precision(.fractionLength(0...1))) + "M"
        }
    }
}
