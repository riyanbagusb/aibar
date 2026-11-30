import Foundation

public struct TokenUsage: Sendable, Equatable {
    public var inputTokens: Int = 0
    public var outputTokens: Int = 0
    public var usedPercentage: Double?
    public var quotas: [QuotaBucket] = []

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        usedPercentage: Double? = nil,
        quotas: [QuotaBucket] = []
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.usedPercentage = usedPercentage
        self.quotas = quotas
    }

    public var lowestQuotaPercentage: Double? {
        quotas.map(\.remainingPercentage).min()
    }

    public var summary: String {
        var parts = ["▲ \(Self.compact(inputTokens)) ▼ \(Self.compact(outputTokens))"]
        if let pct = usedPercentage, pct > 0 {
            parts.append("\(Int(pct.rounded()))%")
        }
        if let quotaSummary = Self.compactQuotaSummary(quotas) {
            parts.append(quotaSummary)
        }
        return parts.joined(separator: " · ")
    }

    public static func compactQuotaSummary(_ quotas: [QuotaBucket]) -> String? {
        guard !quotas.isEmpty else { return nil }
        if quotas.count == 1, let only = quotas.first {
            let label = compactBucketLabel(only.name)
            return "\(label) \(Int(only.remainingPercentage.rounded()))%"
        }
        if quotas.count == 2 {
            return quotas.map { "\(compactBucketLabel($0.name)) \(Int($0.remainingPercentage.rounded()))%" }
                .joined(separator: " · ")
        }
        if let lowest = quotas.min(by: { $0.remainingPercentage < $1.remainingPercentage }) {
            let label = compactBucketLabel(lowest.name)
            return "\(label) \(Int(lowest.remainingPercentage.rounded()))%"
        }
        return nil
    }

    public static func compactBucketLabel(_ name: String) -> String {
        let lower = name.lowercased()
        if lower == "5h" || lower.contains("five_hour") || lower.contains("5-hour") {
            return "5h"
        }
        if lower == "7d" || lower.contains("seven_day") || lower.contains("weekly") {
            return "7d"
        }
        if lower.contains("pro") {
            return "Pro"
        }
        if lower.contains("flash") {
            return "Flash"
        }
        if lower.contains("claude") {
            return "Claude"
        }
        let cleaned = name.replacingOccurrences(of: "gemini-", with: "")
        return cleaned.count <= 8 ? cleaned : "Q"
    }

    public static func formatResetDuration(_ seconds: Int) -> String {
        if seconds <= 60 { return "<1m" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let mins = (seconds % 3_600) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(mins)m"
    }

    public static func compact(_ n: Int) -> String {
        switch n {
        case ..<1_000: return "\(n)"
        case ..<1_000_000: return String(format: "%.1fk", Double(n) / 1_000)
        default: return String(format: "%.1fM", Double(n) / 1_000_000)
        }
    }
}

/// Tracks token usage and model quotas per active session, either directly from
/// statusLine payloads or by tailing Claude / Antigravity transcript JSONL files.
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

    public func usage(for sessionID: String?) -> TokenUsage {
        guard let sessionID else { return TokenUsage() }
        return usageBySession[sessionID] ?? TokenUsage()
    }

    public func updateDirect(
        sessionID: String,
        inputTokens: Int?,
        outputTokens: Int?,
        usedPercentage: Double?,
        quotas: [QuotaBucket] = []
    ) {
        guard inputTokens != nil || outputTokens != nil || usedPercentage != nil || !quotas.isEmpty else {
            return
        }
        if inputTokens != nil || outputTokens != nil {
            directSessions.insert(sessionID)
        }
        var current = usageBySession[sessionID] ?? TokenUsage()
        if let inputTokens { current.inputTokens = inputTokens }
        if let outputTokens { current.outputTokens = outputTokens }
        if let usedPercentage { current.usedPercentage = usedPercentage }
        if !quotas.isEmpty { current.quotas = quotas }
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
                let existingQuotas = usageBySession[sessionID]?.quotas ?? []
                usageBySession[sessionID] = TokenUsage(quotas: existingQuotas)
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
