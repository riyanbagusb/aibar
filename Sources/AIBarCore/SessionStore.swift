import Foundation

public struct SessionState: Sendable, Equatable {
    public let id: String
    public let provider: AIProvider
    public var transcriptPath: String?
    public var cwd: String?
    public var pid: Int32?
    public var isWorking: Bool
    public var lastToolName: String?
    public var pendingPermissionMessage: String?
    public var modelName: String?

    public init(
        id: String,
        provider: AIProvider,
        transcriptPath: String? = nil,
        cwd: String? = nil,
        pid: Int32? = nil,
        isWorking: Bool = false,
        lastToolName: String? = nil,
        pendingPermissionMessage: String? = nil,
        modelName: String? = nil
    ) {
        self.id = id
        self.provider = provider
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.pid = pid
        self.isWorking = isWorking
        self.lastToolName = lastToolName
        self.pendingPermissionMessage = pendingPermissionMessage
        self.modelName = modelName
    }
}

/// Pure state container tracking active Claude Code and Antigravity CLI sessions.
public final class SessionStore {
    public private(set) var sessions: [String: SessionState] = [:]
    public private(set) var activeSessionID: String?

    public init() {}

    public var activeSession: SessionState? {
        guard let id = activeSessionID else { return nil }
        return sessions[id]
    }

    public var isEmpty: Bool {
        sessions.isEmpty
    }

    @discardableResult
    public func apply(_ event: NormalizedEvent) -> SessionState? {
        let sessionID = event.sessionID ?? event.pid.map { "\(event.provider.rawValue)-pid-\($0)" } ?? event.provider.rawValue

        // When Antigravity's statusLine starts before the first prompt, it uses a provisional
        // "<provider>-pid-<pid>" key. Once a real conversationId arrives for that PID, merge it.
        if let pid = event.pid {
            let provisionalID = "\(event.provider.rawValue)-pid-\(pid)"
            if sessionID != provisionalID, let provisional = sessions.removeValue(forKey: provisionalID) {
                var merged = sessions[sessionID] ?? SessionState(id: sessionID, provider: event.provider)
                merged.transcriptPath = merged.transcriptPath ?? provisional.transcriptPath
                merged.cwd = merged.cwd ?? provisional.cwd
                merged.pid = merged.pid ?? provisional.pid
                merged.lastToolName = merged.lastToolName ?? provisional.lastToolName
                merged.modelName = merged.modelName ?? provisional.modelName
                sessions[sessionID] = merged
                if activeSessionID == provisionalID {
                    activeSessionID = sessionID
                }
            }
        }

        if case .sessionEnd = event.kind {
            sessions.removeValue(forKey: sessionID)
            if activeSessionID == sessionID {
                activeSessionID = sessions.keys.sorted().first
            }
            return nil
        }

        var state = sessions[sessionID] ?? SessionState(id: sessionID, provider: event.provider)
        if let path = event.transcriptPath { state.transcriptPath = path }
        if let cwd = event.cwd { state.cwd = cwd }
        if let pid = event.pid, pid > 1 { state.pid = pid }

        switch event.kind {
        case .sessionStart:
            state.pendingPermissionMessage = nil

        case .sessionEnd:
            break

        case let .preToolUse(toolName):
            state.isWorking = true
            if let toolName { state.lastToolName = toolName }

        case .postToolUse:
            state.lastToolName = nil
            state.pendingPermissionMessage = nil

        case .turnStart:
            state.isWorking = true
            state.pendingPermissionMessage = nil

        case .turnEnd:
            state.isWorking = false
            state.lastToolName = nil
            state.pendingPermissionMessage = nil

        case let .permissionRequest(message):
            state.isWorking = false
            state.pendingPermissionMessage = message

        case let .statusUpdate(status):
            if let model = status.modelName {
                state.modelName = model
            }
            if let agentState = status.agentState {
                state.isWorking = (agentState == "working" || agentState == "tool_use" || agentState == "reviewing")
            }
            if status.toolConfirmationPending {
                state.isWorking = false
                if let tool = state.lastToolName {
                    state.pendingPermissionMessage = "Antigravity: allow \(tool)?"
                } else {
                    state.pendingPermissionMessage = "Antigravity needs your approval"
                }
            } else {
                state.pendingPermissionMessage = nil
            }
        }

        sessions[sessionID] = state
        activeSessionID = sessionID
        return state
    }

    public func selectSession(id: String) {
        guard sessions[id] != nil else { return }
        activeSessionID = id
    }

    /// Removes sessions whose host CLI process has exited.
    @discardableResult
    public func pruneDeadProcesses(isAlive: (Int32) -> Bool) -> Bool {
        let deadIDs = sessions.compactMap { id, state -> String? in
            guard let pid = state.pid else { return nil }
            return isAlive(pid) ? nil : id
        }
        guard !deadIDs.isEmpty else { return false }
        for id in deadIDs {
            sessions.removeValue(forKey: id)
        }
        if let active = activeSessionID, sessions[active] == nil {
            activeSessionID = sessions.keys.sorted().first
        }
        return true
    }
}
