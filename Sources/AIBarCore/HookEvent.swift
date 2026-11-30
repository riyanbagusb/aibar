import Foundation

public struct StatusUpdate: Sendable, Equatable {
    public let agentState: String?
    public let toolConfirmationPending: Bool
    public let modelName: String?
    public let conversationTitle: String?
    public let inputTokens: Int?
    public let outputTokens: Int?
    public let usedPercentage: Double?

    public init(
        agentState: String? = nil,
        toolConfirmationPending: Bool = false,
        modelName: String? = nil,
        conversationTitle: String? = nil,
        inputTokens: Int? = nil,
        outputTokens: Int? = nil,
        usedPercentage: Double? = nil
    ) {
        self.agentState = agentState
        self.toolConfirmationPending = toolConfirmationPending
        self.modelName = modelName
        self.conversationTitle = conversationTitle
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.usedPercentage = usedPercentage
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

        let provider: AIProvider
        if let hint = providerHint {
            provider = hint
        } else if payload.product == "antigravity" || payload.hookEventNameCamel != nil || payload.conversationId != nil || isStatusLine {
            provider = .antigravity
        } else if payload.hookEventNameSnake != nil || payload.sessionIdSnake != nil {
            provider = .claude
        } else {
            return nil
        }

        if isStatusLine {
            let rawID = nonEmpty(payload.conversationId) ?? nonEmpty(payload.sessionIdSnake)
            let sessionID = rawID ?? pid.map { "\(provider.rawValue)-pid-\($0)" }
            let status = StatusUpdate(
                agentState: nonEmpty(payload.agentStateSnake),
                toolConfirmationPending: payload.toolConfirmationPending ?? false,
                modelName: nonEmpty(payload.model?.displayName) ?? nonEmpty(payload.model?.id),
                conversationTitle: nonEmpty(payload.conversationTitle),
                inputTokens: payload.contextWindow?.totalInputTokens,
                outputTokens: payload.contextWindow?.totalOutputTokens,
                usedPercentage: payload.contextWindow?.usedPercentage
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
