import Foundation

/// What a session's transcript says about it: the model, how full its context is, and how much
/// it has written. Claude Code's transcript format is internal and changes between versions, so
/// everything here is optional and a line that doesn't parse is skipped.
struct TranscriptUsage: Equatable, Sendable {
    var model: String?
    /// Tokens sent with the latest request, cache included: how full the context window is.
    var contextTokens = 0
    var outputTokens = 0
}

/// Reads transcripts incrementally, picking up from where it left off in each file.
actor TranscriptReader {
    private struct Progress {
        var offset: UInt64 = 0
        var remainder = Data()
        var usage = TranscriptUsage()
        /// Output tokens per message. A message's content blocks each get a line repeating
        /// its usage, so they're counted once, at the largest figure seen.
        var outputByMessage: [String: Int] = [:]
    }

    private var progress: [String: Progress] = [:]

    func usage(at path: String) -> TranscriptUsage? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        var state = progress[path] ?? Progress()
        let size = (try? handle.seekToEnd()) ?? 0
        if size < state.offset { state = Progress() } // rewritten or replaced
        guard size > state.offset else { return state.usage }

        try? handle.seek(toOffset: state.offset)
        let chunk = handle.readData(ofLength: Int(min(size - state.offset, 256 << 20)))
        state.offset += UInt64(chunk.count)

        var data = state.remainder + chunk
        let marker = Data("\"assistant\"".utf8)
        while let newline = data.firstIndex(of: UInt8(ascii: "\n")) {
            let line = data[data.startIndex..<newline]
            data = data[data.index(after: newline)...]
            guard line.range(of: marker) != nil else { continue }
            Self.read(line, into: &state)
        }
        state.remainder = Data(data)
        state.usage.outputTokens = state.outputByMessage.values.reduce(0, +)
        progress[path] = state
        return state.usage
    }

    func forget(_ path: String) {
        progress[path] = nil
    }

    private static func read(_ line: Data, into state: inout Progress) {
        guard let entry = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              entry["type"] as? String == "assistant", entry["isSidechain"] as? Bool != true,
              let message = entry["message"] as? [String: Any],
              let usage = message["usage"] as? [String: Any] else { return }
        if let model = message["model"] as? String, !model.hasPrefix("<") { state.usage.model = model }
        let context = ["input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]
            .reduce(0) { $0 + (usage[$1] as? Int ?? 0) }
        if context > 0 { state.usage.contextTokens = context }
        let id = message["id"] as? String ?? UUID().uuidString
        state.outputByMessage[id] = max(state.outputByMessage[id] ?? 0, usage["output_tokens"] as? Int ?? 0)
    }
}
