import AppKit
import ApplicationServices

/// The terminal side of the control panel: bringing up the tab an agent runs in, typing into
/// it, and opening a new one with `claude` running.
@MainActor
enum TerminalControl {
    static let terminal = "com.apple.Terminal"
    static let iTerm = "com.googlecode.iterm2"

    /// Terminals Pier can start a new agent in, if installed.
    static var launchers: [(id: String, name: String)] {
        [(iTerm, "iTerm"), (terminal, "Terminal")].filter {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.id) != nil
        }
    }

    private static let runner = ScriptRunner()

    // MARK: - Bringing a session forward

    /// Brings the session's terminal forward, on the exact tab where Terminal or iTerm can be
    /// asked for it. Returns false if there's nothing to bring forward.
    @discardableResult
    static func reveal(_ session: ClaudeSession) async -> Bool {
        guard let bundleID = session.appBundleID else {
            // Started before Pier was watching, or by an app that's gone: show the folder.
            if let folder = session.folder { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
            return false
        }
        if let tty = session.tty, let script = selectTabScript(bundleID: bundleID, tty: tty),
           await runner.run(script) == "ok" {
            return true
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        return app.activate()
    }

    private static func selectTabScript(bundleID: String, tty: String) -> String? {
        let tty = appleScriptString(tty)
        switch bundleID {
        case terminal:
            return """
            tell application id "\(terminal)"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is \(tty) then
                            set selected tab of w to t
                            set index of w to 1
                            activate
                            return "ok"
                        end if
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        case iTerm:
            return """
            tell application id "\(iTerm)"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is \(tty) then
                                select w
                                select t
                                select s
                                activate
                                return "ok"
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return "missing"
            """
        default:
            return nil
        }
    }

    // MARK: - Typing into a session

    /// Typing goes through the keyboard, so it reaches any terminal, and needs Accessibility.
    static var canType: Bool { AXIsProcessTrusted() }

    static func requestTypingPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    enum SendResult { case sent, needsPermission, notFound }

    /// Brings the session's tab forward and types `text` into it, then Return. Only types once
    /// that terminal is actually in front, so keystrokes never land somewhere else.
    static func send(_ text: String, to session: ClaudeSession, pressReturn: Bool = true) async -> SendResult {
        guard canType else { return .needsPermission }
        guard await reveal(session), await waitForFront(session.appBundleID) else { return .notFound }
        let source = CGEventSource(stateID: .hidSystemState)
        let units = Array(text.utf16)
        for start in stride(from: 0, to: units.count, by: 16) {
            let chunk = Array(units[start..<min(start + 16, units.count)])
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                event?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                event?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(4))
        }
        if pressReturn {
            try? await Task.sleep(for: .milliseconds(60))
            tap(36, source: source)
        }
        return .sent
    }

    /// Escape, which stops Claude mid-turn.
    static func interrupt(_ session: ClaudeSession) async -> SendResult {
        guard canType else { return .needsPermission }
        guard await reveal(session), await waitForFront(session.appBundleID) else { return .notFound }
        tap(53, source: CGEventSource(stateID: .hidSystemState))
        return .sent
    }

    private static func tap(_ key: CGKeyCode, source: CGEventSource?) {
        CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)?.post(tap: .cghidEventTap)
    }

    private static func waitForFront(_ bundleID: String?) async -> Bool {
        guard let bundleID else { return false }
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleID {
                try? await Task.sleep(for: .milliseconds(120)) // let the tab switch settle
                return true
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    // MARK: - New agents

    /// Opens a new window in `bundleID` (Terminal or iTerm) and starts `claude` in `folder`.
    static func startAgent(in folder: URL, using bundleID: String) async {
        let command = appleScriptString("cd " + shellQuoted(folder.path) + " && claude")
        let script: String
        if bundleID == iTerm {
            script = """
            tell application id "\(iTerm)"
                activate
                set w to (create window with default profile)
                tell current session of w to write text \(command)
            end tell
            """
        } else {
            script = """
            tell application id "\(terminal)"
                activate
                do script \(command)
            end tell
            """
        }
        _ = await runner.run(script)
    }

    private static func shellQuoted(_ string: String) -> String {
        "'" + string.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptString(_ string: String) -> String {
        "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

/// Runs AppleScript one script at a time off the main thread.
private actor ScriptRunner {
    func run(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { NSLog("Pier: script failed: \(error)") }
        return result?.stringValue
    }
}
