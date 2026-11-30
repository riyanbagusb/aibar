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
            parts.append(String(format: "%.2f%%", pct))
        }
        if let quotaSummary = Self.compactQuotaSummary(quotas) {
            parts.append(quotaSummary)
        }
        return parts.joined(separator: " · ")
    }

    public static func compactQuotaSummary(_ quotas: [QuotaBucket]) -> String? {
        guard !quotas.isEmpty else { return nil }

        let fiveHour = bestBucket(in: quotas, matching: .fiveHour)
        let sevenDay = bestBucket(in: quotas, matching: .sevenDay)

        if fiveHour != nil || sevenDay != nil {
            var parts: [String] = []
            if let q5 = fiveHour {
                parts.append(formatBucketSummary(label: "5h", bucket: q5))
            }
            if let q7 = sevenDay {
                parts.append(formatBucketSummary(label: "7d", bucket: q7))
            }
            // If only one window type matched and there are other distinct buckets, show the lowest other too.
            if parts.count == 1,
               let other = quotas
                .filter({ $0 != fiveHour && $0 != sevenDay })
                .min(by: { $0.remainingPercentage < $1.remainingPercentage }) {
                parts.append(formatBucketSummary(
                    label: compactBucketLabel(other.name, resetInSeconds: other.resetInSeconds),
                    bucket: other
                ))
            }
            return parts.joined(separator: " · ")
        }

        if quotas.count <= 2 {
            return quotas.map {
                formatBucketSummary(
                    label: compactBucketLabel($0.name, resetInSeconds: $0.resetInSeconds),
                    bucket: $0
                )
            }.joined(separator: " · ")
        }

        let topTwo = quotas
            .sorted { $0.remainingPercentage < $1.remainingPercentage }
            .prefix(2)
        return topTwo.map {
            formatBucketSummary(
                label: compactBucketLabel($0.name, resetInSeconds: $0.resetInSeconds),
                bucket: $0
            )
        }.joined(separator: " · ")
    }

    private static func formatBucketSummary(label: String, bucket: QuotaBucket) -> String {
        let base = String(format: "%@ %.2f%%", label, bucket.remainingPercentage)
        guard let reset = bucket.resetInSeconds else { return base }
        return "\(base) (\(formatResetDuration(reset)))"
    }

    private enum QuotaWindow {
        case fiveHour
        case sevenDay
    }

    private static func bestBucket(in quotas: [QuotaBucket], matching window: QuotaWindow) -> QuotaBucket? {
        let matching = quotas.filter { bucket in
            let lower = bucket.name.lowercased()
            switch window {
            case .fiveHour:
                if lower == "5h" || lower.contains("five_hour") || lower.contains("5-hour") || lower.contains("5h") {
                    return true
                }
                if let reset = bucket.resetInSeconds, reset > 0, reset <= 6 * 3_600 {
                    return true
                }
                return false
            case .sevenDay:
                if lower == "7d" || lower.contains("seven_day") || lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") {
                    return true
                }
                if let reset = bucket.resetInSeconds, reset > 24 * 3_600 {
                    return true
                }
                return false
            }
        }
        return matching.min(by: { $0.remainingPercentage < $1.remainingPercentage })
    }

    public static func compactBucketLabel(_ name: String, resetInSeconds: Int? = nil) -> String {
        let lower = name.lowercased()
        if lower == "5h" || lower.contains("five_hour") || lower.contains("5-hour") || lower.contains("5h") {
            return "5h"
        }
        if lower == "7d" || lower.contains("seven_day") || lower.contains("weekly") || lower.contains("7-day") || lower.contains("7d") {
            return "7d"
        }
        if let reset = resetInSeconds {
            if reset > 0 && reset <= 6 * 3_600 { return "5h" }
            if reset > 24 * 3_600 { return "7d" }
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
        if seconds <= 0 { return "0m" }
        if seconds < 60 { return "<1m" }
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
    private var quotaUpdatedAtBySession: [String: Date] = [:]
    private var directSessions: Set<String> = []
    private var cursors: [String: TranscriptCursor] = [:]
    private var timer: Timer?

    public init() {}

    public func summary(for sessionID: String?, at now: Date = Date()) -> String {
        usage(for: sessionID, at: now).summary
    }

    public func usage(for sessionID: String?, at now: Date = Date()) -> TokenUsage {
        guard let sessionID, var usage = usageBySession[sessionID] else { return TokenUsage() }
        if let updatedAt = quotaUpdatedAtBySession[sessionID], !usage.quotas.isEmpty {
            let elapsed = max(0, Int(now.timeIntervalSince(updatedAt)))
            if elapsed > 0 {
                usage.quotas = usage.quotas.map { bucket in
                    QuotaBucket(
                        name: bucket.name,
                        remainingPercentage: bucket.remainingPercentage,
                        resetInSeconds: bucket.resetInSeconds.map { max(0, $0 - elapsed) }
                    )
                }
            }
        }
        return usage
    }

    public func updateDirect(
        sessionID: String,
        inputTokens: Int?,
        outputTokens: Int?,
        usedPercentage: Double?,
        quotas: [QuotaBucket] = [],
        at now: Date = Date()
    ) {
        guard inputTokens != nil || outputTokens != nil || usedPercentage != nil || !quotas.isEmpty else {
            return
        }
        if inputTokens != nil || outputTokens != nil {
            directSessions.insert(sessionID)
            syncPollingTimer()
        }
        var current = usageBySession[sessionID] ?? TokenUsage()
        if let inputTokens { current.inputTokens = inputTokens }
        if let outputTokens { current.outputTokens = outputTokens }
        if let usedPercentage { current.usedPercentage = usedPercentage }
        if !quotas.isEmpty {
            current.quotas = quotas
            quotaUpdatedAtBySession[sessionID] = now
        }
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
        syncPollingTimer()
        pollSession(sessionID)
    }

    public func removeSession(_ sessionID: String) {
        usageBySession.removeValue(forKey: sessionID)
        quotaUpdatedAtBySession.removeValue(forKey: sessionID)
        directSessions.remove(sessionID)
        cursors.removeValue(forKey: sessionID)
        syncPollingTimer()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func syncPollingTimer() {
        let needsPolling = cursors.keys.contains { !directSessions.contains($0) }
        if !needsPolling {
            stop()
            return
        }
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
