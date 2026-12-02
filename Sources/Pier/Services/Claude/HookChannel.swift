import Darwin
import Foundation

/// The line between a hook process and the running Pier: a Unix socket only this user can open.
/// A hook writes its event as one line of JSON. For a permission request it then waits on the
/// same connection for Pier's answer, one line back, or the connection closing without one.
enum HookChannel {
    static let socketURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pier/claude.sock")

    static func address() -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketURL.path.utf8CString)
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            path.withUnsafeBytes { buffer.copyMemory(from: $0) }
        }
        return address
    }

    static func noSigPipe(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func writeAll(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 { if errno == EINTR { continue }; return false }
                offset += written
            }
            return true
        }
    }

    /// Reads up to the first newline, or until the other side closes.
    static func readLine(from fd: Int32, limit: Int = 4 << 20) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while data.count < limit {
            let count = read(fd, &buffer, buffer.count)
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 { break }
            if let newline = buffer[0..<count].firstIndex(of: UInt8(ascii: "\n")) {
                data.append(contentsOf: buffer[0..<newline])
                return data
            }
            data.append(contentsOf: buffer[0..<count])
        }
        return data
    }
}

/// One hook waiting on Pier for a permission decision.
final class HookReply: @unchecked Sendable {
    let id = UUID()
    private let fd: Int32
    private let lock = NSLock()
    private var isOpen = true
    private var hangUpSource: DispatchSourceRead?

    fileprivate init(fd: Int32, onHangUp: @escaping @Sendable (UUID) -> Void) {
        self.fd = fd
        // Readable with nothing to read means the hook is gone: Claude Code timed it out, or
        // the question was answered in the terminal and the session moved on.
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .utility))
        source.setEventHandler { [weak self] in
            var byte: UInt8 = 0
            guard let self, recv(fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT) == 0, self.close() else { return }
            onHangUp(self.id)
        }
        source.resume()
        hangUpSource = source
    }

    /// False once the answer is sent or the hook has gone.
    var isWaiting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isOpen
    }

    /// Sends the answer, or nothing at all, which leaves the question to the terminal.
    func send(_ data: Data?) {
        lock.lock()
        defer { lock.unlock() }
        guard isOpen else { return }
        if let data { _ = HookChannel.writeAll(data + Data("\n".utf8), to: fd) }
        closeLocked()
    }

    @discardableResult
    private func close() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard isOpen else { return false }
        closeLocked()
        return true
    }

    private func closeLocked() {
        isOpen = false
        hangUpSource?.cancel()
        hangUpSource = nil
        Darwin.close(fd)
    }
}

/// Pier's end: accepts hook connections and hands each event to `handler` on the main actor.
/// `onHangUp` reports a waiting hook that went away before it got an answer.
final class HookServer: @unchecked Sendable {
    typealias Handler = @MainActor (_ event: [String: Any], _ reply: HookReply?) -> Void

    private let handler: Handler
    private let onHangUp: @MainActor (UUID) -> Void
    private let queue = DispatchQueue(label: "pier.claude.hooks", qos: .userInitiated, attributes: .concurrent)
    private var listenSource: DispatchSourceRead?

    init(handler: @escaping Handler, onHangUp: @escaping @MainActor (UUID) -> Void) {
        self.handler = handler
        self.onHangUp = onHangUp
    }

    func start() {
        guard var address = HookChannel.address() else { return }
        let url = HookChannel.socketURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        unlink(url.path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, listen(fd, 32) == 0 else {
            NSLog("Pier: couldn't listen for Claude Code hooks: \(String(cString: strerror(errno)))")
            close(fd)
            return
        }
        chmod(url.path, 0o600)

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            let client = accept(fd, nil, nil)
            guard client >= 0 else { return }
            HookChannel.noSigPipe(client)
            self?.queue.async { self?.serve(client) }
        }
        source.resume()
        listenSource = source
    }

    private func serve(_ fd: Int32) {
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard let line = HookChannel.readLine(from: fd), !line.isEmpty,
              let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            close(fd)
            return
        }
        let handler = handler
        guard event["hook_event_name"] as? String == "PermissionRequest" else {
            close(fd)
            Task { @MainActor in handler(event, nil) }
            return
        }
        var noTimeout = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &noTimeout, socklen_t(MemoryLayout<timeval>.size))
        let box = UnsafeEventBox(event)
        let onHangUp = onHangUp
        let reply = HookReply(fd: fd) { id in Task { @MainActor in onHangUp(id) } }
        Task { @MainActor in handler(box.event, reply) }
    }
}

/// JSON objects are plain values; this only carries one across to the main actor.
private struct UnsafeEventBox: @unchecked Sendable {
    let event: [String: Any]
    init(_ event: [String: Any]) { self.event = event }
}
