import Foundation

public struct QuotaBucket: Sendable, Equatable {
    public let name: String
    public let remainingPercentage: Double
    public let resetInSeconds: Int?

    public init(name: String, remainingPercentage: Double, resetInSeconds: Int? = nil) {
        self.name = name
        self.remainingPercentage = remainingPercentage
        self.resetInSeconds = resetInSeconds
    }
}

public struct StatusUpdate: Sendable, Equatable {
    public let agentState: String?
    public let toolConfirmationPending: Bool
    public let modelName: String?
    public let conversationTitle: String?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let usedPercentage: Double?
    public let quotas: [QuotaBucket]

    public init(
        agentState: String? = nil,
        toolConfirmationPending: Bool = false,
        modelName: String? = nil,
        conversationTitle: String? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        usedPercentage: Double? = nil,
        quotas: [QuotaBucket] = []
    ) {
        self.agentState = agentState
        self.toolConfirmationPending = toolConfirmationPending
        self.modelName = modelName
        self.conversationTitle = conversationTitle
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.usedPercentage = usedPercentage
        self.quotas = quotas
    }
}

public enum EventKind: Sendable, Equatable {
    case sessionStart
    case sessionEnd
    case preToolUse(toolName: String?)
    case postToolUse(toolName: String?)
    case turnStart
    case turnEnd
    case permissionRequest(message: String)
    case statusUpdate(StatusUpdate)
}

public struct NormalizedEvent: Sendable, Equatable {
    public let provider: AIProvider
    public let kind: EventKind
    public let sessionID: String?
    public let transcriptPath: String?
    public let cwd: String?
    public let pid: Int32?
    public let tty: String?
    public let processName: String?

    public init(
        provider: AIProvider,
        kind: EventKind,
        sessionID: String? = nil,
        transcriptPath: String? = nil,
        cwd: String? = nil,
        pid: Int32? = nil,
        tty: String? = nil,
        processName: String? = nil
    ) {
        self.provider = provider
        self.kind = kind
        self.sessionID = sessionID
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.pid = pid
        self.tty = tty
        self.processName = processName
    }
}

public enum HookEventDecoder {
    public static func decode(from data: Data) -> NormalizedEvent? {
        if let envelope = try? JSONDecoder().decode(EnvelopeDTO.self, from: data),
           let payload = envelope.payload {
            return normalize(
                payload: payload,
                providerHint: envelope.provider,
                sourceHint: envelope.source,
                pid: envelope.pid,
                tty: nonEmpty(envelope.tty),
                processName: nonEmpty(envelope.processName)
            )
        }

        if let payload = try? JSONDecoder().decode(PayloadDTO.self, from: data) {
            return normalize(
                payload: payload,
                providerHint: nil,
                sourceHint: nil,
                pid: nil,
                tty: nil,
                processName: nil
            )
        }

        return nil
    }

    private static func normalize(
        payload: PayloadDTO,
        providerHint: AIProvider?,
        sourceHint: String?,
        pid: Int32?,
        tty: String?,
        processName: String?
    ) -> NormalizedEvent? {
        let isStatusLine = sourceHint == "statusline"
            || payload.agentStateSnake != nil
            || payload.contextWindow != nil
            || payload.toolConfirmationPending != nil
            || payload.quota != nil
            || payload.rateLimits != nil

        let provider: AIProvider
        if let hint = providerHint {
            provider = hint
        } else if payload.product == "antigravity" || payload.hookEventNameCamel != nil || payload.conversationId != nil || payload.quota != nil {
            provider = .antigravity
        } else if payload.hookEventNameSnake != nil || payload.sessionIdSnake != nil || payload.rateLimits != nil {
            provider = .claude
        } else if isStatusLine {
            provider = .antigravity
        } else {
            return nil
        }

        if isStatusLine {
            let rawID = nonEmpty(payload.conversationId) ?? nonEmpty(payload.sessionIdSnake)
            let sessionID = rawID ?? pid.map { "\(provider.rawValue)-pid-\($0)" }
            let quotas = extractQuotas(from: payload)
            let status = StatusUpdate(
                agentState: nonEmpty(payload.agentStateSnake),
                toolConfirmationPending: payload.toolConfirmationPending ?? false,
                modelName: nonEmpty(payload.model?.displayName) ?? nonEmpty(payload.model?.id),
                conversationTitle: nonEmpty(payload.conversationTitle),
                inputTokens: payload.contextWindow?.totalInputTokens,
                outputTokens: payload.contextWindow?.totalOutputTokens,
                usedPercentage: payload.contextWindow?.usedPercentage,
                quotas: quotas
            )
            return NormalizedEvent(
                provider: provider,
                kind: .statusUpdate(status),
                sessionID: sessionID,
                transcriptPath: nonEmpty(payload.transcriptPathSnake),
                cwd: nonEmpty(payload.cwd),
                pid: pid,
                tty: tty,
                processName: processName
            )
        }

        switch provider {
        case .claude:
            guard let eventName = payload.hookEventNameSnake else { return nil }
            let kind: EventKind
            switch eventName {
            case "SessionStart":
                kind = .sessionStart
            case "SessionEnd":
                kind = .sessionEnd
            case "UserPromptSubmit":
                kind = .turnStart
            case "Stop":
                kind = .turnEnd
            case "Notification":
                guard let msg = payload.message,
                      msg.localizedCaseInsensitiveContains("permission") else {
                    return nil
                }
                kind = .permissionRequest(message: msg)
            default:
                return nil
            }
            return NormalizedEvent(
                provider: .claude,
                kind: kind,
                sessionID: nonEmpty(payload.sessionIdSnake) ?? pid.map { "claude-pid-\($0)" },
                transcriptPath: nonEmpty(payload.transcriptPathSnake),
                cwd: nonEmpty(payload.cwd),
                pid: pid,
                tty: tty,
                processName: processName
            )

        case .antigravity:
            guard let eventName = payload.hookEventNameCamel else { return nil }
            let kind: EventKind
            switch eventName {
            case "SessionStart":
                kind = .sessionStart
            case "PreToolUse":
                kind = .preToolUse(toolName: nonEmpty(payload.toolCall?.name))
            case "PostToolUse":
                kind = .postToolUse(toolName: nonEmpty(payload.toolCall?.name))
            case "PreInvocation":
                kind = .turnStart
            case "PostInvocation", "Stop":
                kind = .turnEnd
            default:
                return nil
            }
            return NormalizedEvent(
                provider: .antigravity,
                kind: kind,
                sessionID: nonEmpty(payload.conversationId) ?? pid.map { "antigravity-pid-\($0)" },
                transcriptPath: nonEmpty(payload.transcriptPathCamel),
                cwd: nonEmpty(payload.cwd),
                pid: pid,
                tty: tty,
                processName: processName
            )
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        return value
    }

    private static func extractQuotas(from payload: PayloadDTO) -> [QuotaBucket] {
        var buckets: [QuotaBucket] = []
        if let quotaMap = payload.quota {
            for key in quotaMap.keys.sorted() {
                guard let entry = quotaMap[key], entry.disabled != true else { continue }
                if let frac = entry.remainingFraction {
                    let pct = max(0, min(100, frac * 100.0))
                    buckets.append(QuotaBucket(
                        name: key,
                        remainingPercentage: pct,
                        resetInSeconds: entry.resetInSeconds
                    ))
                }
            }
        }
        if let limits = payload.rateLimits {
            let now = Date().timeIntervalSince1970
            if let five = limits.fiveHour, let used = five.usedPercentage {
                let remaining = max(0, min(100, 100.0 - used))
                let reset = five.resetsAt.map { max(0, Int($0 - now)) }
                buckets.append(QuotaBucket(name: "5h", remainingPercentage: remaining, resetInSeconds: reset))
            }
            if let seven = limits.sevenDay, let used = seven.usedPercentage {
                let remaining = max(0, min(100, 100.0 - used))
                let reset = seven.resetsAt.map { max(0, Int($0 - now)) }
                buckets.append(QuotaBucket(name: "7d", remainingPercentage: remaining, resetInSeconds: reset))
            }
        }
        return buckets
    }
}

private struct EnvelopeDTO: Decodable {
    let provider: AIProvider?
    let source: String?
    let pid: Int32?
    let tty: String?
    let processName: String?
    let payload: PayloadDTO?
}

private struct PayloadDTO: Decodable {
    // Claude Code hook fields (snake_case)
    let hookEventNameSnake: String?
    let sessionIdSnake: String?
    let transcriptPathSnake: String?
    let message: String?

    // Antigravity CLI hook fields (camelCase)
    let hookEventNameCamel: String?
    let conversationId: String?
    let transcriptPathCamel: String?
    let toolCall: ToolCallDTO?

    // Shared
    let cwd: String?

    // Antigravity CLI statusLine fields
    let product: String?
    let agentStateSnake: String?
    let toolConfirmationPending: Bool?
    let conversationTitle: String?
    let model: ModelDTO?
    let contextWindow: ContextWindowDTO?
    let quota: [String: AntigravityQuotaDTO]?
    let rateLimits: ClaudeRateLimitsDTO?

    enum CodingKeys: String, CodingKey {
        case hookEventNameSnake = "hook_event_name"
        case sessionIdSnake = "session_id"
        case transcriptPathSnake = "transcript_path"
        case message
        case hookEventNameCamel = "hookEventName"
        case conversationId
        case transcriptPathCamel = "transcriptPath"
        case toolCall
        case cwd
        case product
        case agentStateSnake = "agent_state"
        case toolConfirmationPending = "tool_confirmation_pending"
        case conversationTitle = "conversation_title"
        case model
        case contextWindow = "context_window"
        case quota
        case rateLimits = "rate_limits"
    }
}

private struct AntigravityQuotaDTO: Decodable {
    let remainingFraction: Double?
    let resetInSeconds: Int?
    let disabled: Bool?

    enum CodingKeys: String, CodingKey {
        case remainingFraction = "remaining_fraction"
        case resetInSeconds = "reset_in_seconds"
        case disabled
    }
}

private struct ClaudeRateLimitsDTO: Decodable {
    let fiveHour: ClaudeRateLimitWindowDTO?
    let sevenDay: ClaudeRateLimitWindowDTO?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
    }
}

private struct ClaudeRateLimitWindowDTO: Decodable {
    let usedPercentage: Double?
    let resetsAt: Double?

    enum CodingKeys: String, CodingKey {
        case usedPercentage = "used_percentage"
        case resetsAt = "resets_at"
    }
}

private struct ToolCallDTO: Decodable {
    let name: String?
}

private struct ModelDTO: Decodable {
    let id: String?
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

private struct ContextWindowDTO: Decodable {
    let totalInputTokens: Int?
    let totalOutputTokens: Int?
    let usedPercentage: Double?

    enum CodingKeys: String, CodingKey {
        case totalInputTokens = "total_input_tokens"
        case totalOutputTokens = "total_output_tokens"
        case usedPercentage = "used_percentage"
    }
}
