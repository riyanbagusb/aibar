import Foundation

public struct TokenUsage: Sendable, Equatable {
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var usedPercentage: Double?

    public init(inputTokens: Int = 0, outputTokens: Int = 0, usedPercentage: Double? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.usedPercentage = usedPercentage
    }

    public var summary: String {
        let base = "▲ \(Self.compact(inputTokens)) ▼ \(Self.compact(outputTokens))"
        if let pct = usedPercentage, pct > 0 {
            return "\(base) · \(Int(pct.rounded()))%"
        }
        return base
    }

    public static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fk", Double(n) / 1_000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}

/// Tracks token usage per active session, either directly from Antigravity's
/// statusLine payload or by tailing Claude / Antigravity transcript JSONL files.
public final class UsageTracker: @unchecked Sendable {
    public var onUpdate: (@Sendable () -> Void)?

    private struct TranscriptCursor {
        let url: URL
        let provider: AIProvider
        var readOffset: UInt64 = 0
    }

    private var usageBySession: [String: TokenUsage] = [:]
    private var directSessions: Set<String> = []
    private var cursors: [String: TranscriptCursor] = [:]
    private var timer: Timer?

    public init() {}

    public func summary(for sessionID: String?) -> String {
        guard let sessionID, let usage = usageBySession[sessionID] else {
            return TokenUsage().summary
        }
        return usage.summary
    }

    public func usage(for sessionID: String) -> TokenUsage {
        usageBySession[sessionID] ?? TokenUsage()
    }

    public func updateDirect(
        sessionID: String,
        inputTokens: Int?,
        outputTokens: Int?,
        usedPercentage: Double?
    ) {
        guard inputTokens != nil || outputTokens != nil || usedPercentage != nil else { return }
        directSessions.insert(sessionID)
        var current = usageBySession[sessionID] ?? TokenUsage()
        if let inputTokens { current.inputTokens = inputTokens }
        if let outputTokens { current.outputTokens = outputTokens }
        if let usedPercentage { current.usedPercentage = usedPercentage }
        if usageBySession[sessionID] != current {
            usageBySession[sessionID] = current
            notifyUpdate()
        }
    }

    public func watch(sessionID: String, transcriptPath: String, provider: AIProvider) {
        let url = URL(fileURLWithPath: transcriptPath)
        if cursors[sessionID]?.url != url {
            cursors[sessionID] = TranscriptCursor(url: url, provider: provider, readOffset: 0)
            if !directSessions.contains(sessionID) {
                usageBySession[sessionID] = TokenUsage()
            }
        }
        ensurePolling()
        pollSession(sessionID)
    }

    public func removeSession(_ sessionID: String) {
        usageBySession.removeValue(forKey: sessionID)
        directSessions.remove(sessionID)
        cursors.removeValue(forKey: sessionID)
        if cursors.isEmpty {
            stop()
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func ensurePolling() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.pollAll()
        }
    }

    private func pollAll() {
        for sessionID in Array(cursors.keys) {
            pollSession(sessionID)
        }
    }

    private func pollSession(_ sessionID: String) {
        guard !directSessions.contains(sessionID),
              var cursor = cursors[sessionID],
              let handle = try? FileHandle(forReadingFrom: cursor.url) else { return }
        defer { try? handle.close() }

        handle.seek(toFileOffset: cursor.readOffset)
        let data = handle.readDataToEndOfFile()
        cursor.readOffset += UInt64(data.count)
        cursors[sessionID] = cursor
        guard !data.isEmpty else { return }

        let delta = Self.parseTranscriptChunk(data, provider: cursor.provider)
        if delta.inputTokens > 0 || delta.outputTokens > 0 {
            var current = usageBySession[sessionID] ?? TokenUsage()
            current.inputTokens += delta.inputTokens
            current.outputTokens += delta.outputTokens
            usageBySession[sessionID] = current
            notifyUpdate()
        }
    }

    /// Parses newly appended JSONL lines for token counts in either Claude Code
    /// or Antigravity CLI transcript format.
    public static func parseTranscriptChunk(_ data: Data, provider: AIProvider) -> TokenUsage {
        var totals = TokenUsage()
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else {
                continue
            }

            switch provider {
            case .claude:
                guard obj["type"] as? String == "assistant",
                      let message = obj["message"] as? [String: Any],
                      let usage = message["usage"] as? [String: Any] else { continue }
                totals.inputTokens += usage["input_tokens"] as? Int ?? 0
                totals.inputTokens += usage["cache_read_input_tokens"] as? Int ?? 0
                totals.inputTokens += usage["cache_creation_input_tokens"] as? Int ?? 0
                totals.outputTokens += usage["output_tokens"] as? Int ?? 0

            case .antigravity:
                let input = obj["input_tokens"] as? Int ?? 0
                let cacheRead = obj["cache_read_tokens"] as? Int ?? 0
                let output = obj["output_tokens"] as? Int ?? 0
                if input > 0 || cacheRead > 0 || output > 0 {
                    totals.inputTokens += input + cacheRead
                    totals.outputTokens += output
                }
            }
        }
        return totals
    }

    private func notifyUpdate() {
        let callback = onUpdate
        if Thread.isMainThread {
            callback?()
        } else {
            DispatchQueue.main.async { callback?() }
        }
    }
}
