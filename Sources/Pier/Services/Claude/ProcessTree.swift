import AppKit
import Darwin

/// Just enough of the process table to find the `claude` process behind a hook, the terminal
/// tab it runs in, and the app that owns that terminal.
enum ProcessTree {
    struct Entry {
        var pid: pid_t
        var parent: pid_t
        var name: String
        /// The controlling terminal, e.g. "/dev/ttys003". Hooks run without one; the `claude`
        /// process that started them has the one its terminal tab gave it.
        var tty: String?
    }

    static func entry(_ pid: pid_t) -> Entry? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
        var tty: String?
        let device = info.kp_eproc.e_tdev
        if device != -1, let cName = devname(device, S_IFCHR) {
            let deviceName = String(cString: cName)
            if deviceName != "??" { tty = "/dev/" + deviceName }
        }
        return Entry(pid: pid, parent: info.kp_eproc.e_ppid, name: name, tty: tty)
    }

    /// `pid` and every process above it, nearest first, stopping before launchd.
    static func lineage(from pid: pid_t) -> [Entry] {
        var chain: [Entry] = []
        var current = pid
        while current > 1, chain.count < 40, let entry = entry(current) {
            chain.append(entry)
            current = entry.parent
        }
        return chain
    }

    static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// The nearest app above `pid`: the terminal, editor, or Claude app the session runs in.
    @MainActor
    static func owningApp(of pid: pid_t) -> NSRunningApplication? {
        for entry in lineage(from: pid) {
            if let app = NSRunningApplication(processIdentifier: entry.pid), app.bundleIdentifier != nil,
               app.activationPolicy == .regular {
                return app
            }
        }
        return nil
    }
}
