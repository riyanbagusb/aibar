import Foundation

public struct SessionState: Sendable, Equatable {
    public let id: String
    public let provider: AIProvider
    public var transcriptPath: String?
    public var cwd: String?
    public var pid: Int32?
    public var tty: String?
    public var processName: String?
    public var isWorking: Bool
    public var lastToolName: String?
    public var pendingPermissionMessage: String?
    public var modelName: String?
    public var conversationTitle: String?
    public var lastTurnCompletedAt: Date?

    public init(
        id: String,
        provider: AIProvider,
        transcriptPath: String? = nil,
        cwd: String? = nil,
        pid: Int32? = nil,
        tty: String? = nil,
        processName: String? = nil,
        isWorking: Bool = false,
        lastToolName: String? = nil,
        pendingPermissionMessage: String? = nil,
        modelName: String? = nil,
        conversationTitle: String? = nil,
        lastTurnCompletedAt: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.transcriptPath = transcriptPath
        self.cwd = cwd
        self.pid = pid
        self.tty = tty
        self.processName = processName
        self.isWorking = isWorking
        self.lastToolName = lastToolName
        self.pendingPermissionMessage = pendingPermissionMessage
        self.modelName = modelName
        self.conversationTitle = conversationTitle
        self.lastTurnCompletedAt = lastTurnCompletedAt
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

        var mergedFromProvisional = false
        // When Antigravity's statusLine starts before the first prompt, it uses a provisional
        // "<provider>-pid-<pid>" key. Once a real conversationId arrives for that PID, merge it.
        if let pid = event.pid {
            let provisionalID = "\(event.provider.rawValue)-pid-\(pid)"
            if sessionID != provisionalID, let provisional = sessions.removeValue(forKey: provisionalID) {
                var merged = sessions[sessionID] ?? SessionState(id: sessionID, provider: event.provider)
                merged.transcriptPath = merged.transcriptPath ?? provisional.transcriptPath
                merged.cwd = merged.cwd ?? provisional.cwd
                merged.pid = merged.pid ?? provisional.pid
                merged.tty = merged.tty ?? provisional.tty
                merged.processName = merged.processName ?? provisional.processName
                merged.lastToolName = merged.lastToolName ?? provisional.lastToolName
                merged.modelName = merged.modelName ?? provisional.modelName
                merged.conversationTitle = merged.conversationTitle ?? provisional.conversationTitle
                sessions[sessionID] = merged
                if activeSessionID == provisionalID {
                    activeSessionID = sessionID
                }
                mergedFromProvisional = true
            }
        }

        if case .sessionEnd = event.kind {
            sessions.removeValue(forKey: sessionID)
            if activeSessionID == sessionID {
                activeSessionID = sessions.keys.sorted().first
            }
            return nil
        }

        let isNewSession = sessions[sessionID] == nil && !mergedFromProvisional
        var state = sessions[sessionID] ?? SessionState(id: sessionID, provider: event.provider)
        if let path = event.transcriptPath { state.transcriptPath = path }
        if let cwd = event.cwd { state.cwd = cwd }
        if let pid = event.pid, pid > 1 { state.pid = pid }
        if let tty = event.tty, tty != "??" { state.tty = tty }
        if let proc = event.processName { state.processName = proc }

        var shouldFocus = isNewSession || activeSessionID == nil || sessions[activeSessionID ?? ""] == nil

        switch event.kind {
        case .sessionStart:
            state.pendingPermissionMessage = nil
            state.lastTurnCompletedAt = nil
            shouldFocus = true

        case .sessionEnd:
            break

        case let .preToolUse(toolName):
            state.isWorking = true
            state.lastTurnCompletedAt = nil
            if let toolName { state.lastToolName = toolName }

        case .postToolUse:
            state.lastToolName = nil
            state.pendingPermissionMessage = nil

        case .turnStart:
            state.isWorking = true
            state.pendingPermissionMessage = nil
            state.lastTurnCompletedAt = nil
            shouldFocus = true

        case .turnEnd:
            state.isWorking = false
            state.lastToolName = nil
            state.pendingPermissionMessage = nil
            state.lastTurnCompletedAt = Date()

        case let .permissionRequest(message):
            state.isWorking = false
            state.lastTurnCompletedAt = nil
            state.pendingPermissionMessage = message
            shouldFocus = true

        case let .statusUpdate(status):
            if let model = status.modelName {
                state.modelName = model
            }
            if let title = status.conversationTitle {
                state.conversationTitle = title
            }
            if let agentState = status.agentState {
                let wasWorking = state.isWorking
                let nowWorking = (agentState == "working" || agentState == "tool_use" || agentState == "reviewing")
                state.isWorking = nowWorking
                if nowWorking {
                    state.lastTurnCompletedAt = nil
                } else if wasWorking && !status.toolConfirmationPending {
                    state.lastTurnCompletedAt = Date()
                }
            }
            if status.toolConfirmationPending {
                state.isWorking = false
                state.lastTurnCompletedAt = nil
                if let tool = state.lastToolName {
                    state.pendingPermissionMessage = "Antigravity: allow \(tool)?"
                } else {
                    state.pendingPermissionMessage = "Antigravity needs your approval"
                }
                shouldFocus = true
            } else {
                state.pendingPermissionMessage = nil
            }
        }

        sessions[sessionID] = state
        if shouldFocus {
            activeSessionID = sessionID
        }
        return state
    }

    public func selectSession(id: String) {
        guard sessions[id] != nil else { return }
        activeSessionID = id
    }

    /// Registers a live discovered Claude session without stealing focus from an active tab.
    @discardableResult
    public func registerDiscoveredClaudeSession(_ discovered: DiscoveredClaudeSession) -> SessionState? {
        if let existing = sessions[discovered.sessionID] {
            return existing
        }
        let state = SessionState(
            id: discovered.sessionID,
            provider: .claude,
            transcriptPath: discovered.transcriptPath,
            cwd: discovered.cwd,
            pid: discovered.pid,
            processName: "claude",
            isWorking: discovered.status == "working" || discovered.status == "running"
        )
        sessions[discovered.sessionID] = state
        if activeSessionID == nil {
            activeSessionID = discovered.sessionID
        }
        return state
    }

    /// Selects the session whose metadata best matches the frontmost terminal window title.
    /// Returns true if `activeSessionID` changed.
    @discardableResult
    public func selectBestMatch(forWindowTitle title: String) -> Bool {
        guard sessions.count > 1, !title.isEmpty else { return false }
        let lowered = title.lowercased()

        var bestScore = 0
        var topCandidates: [SessionState] = []

        for session in sessions.values {
            let score = matchScore(for: session, rawTitle: title, loweredTitle: lowered)
            if score > bestScore {
                bestScore = score
                topCandidates = [session]
            } else if score == bestScore && score > 0 {
                topCandidates.append(session)
            }
        }

        guard bestScore > 0, !topCandidates.isEmpty else {
            return false
        }

        // If the currently active session is already among the top matches, keep it steady.
        if let activeID = activeSessionID, topCandidates.contains(where: { $0.id == activeID }) {
            return false
        }

        // Only switch on a tie when all tied candidates belong to the same provider
        // (e.g. two Claude Code tabs open in the same workspace directory).
        let uniqueProviders = Set(topCandidates.map(\.provider))
        guard uniqueProviders.count == 1 else {
            return false
        }

        let sorted = topCandidates.sorted { lhs, rhs in
            if (lhs.pendingPermissionMessage != nil) != (rhs.pendingPermissionMessage != nil) {
                return lhs.pendingPermissionMessage != nil
            }
            if lhs.isWorking != rhs.isWorking {
                return lhs.isWorking
            }
            return lhs.id < rhs.id
        }

        guard let matched = sorted.first, matched.id != activeSessionID else {
            return false
        }
        activeSessionID = matched.id
        return true
    }

    private func matchScore(for session: SessionState, rawTitle: String, loweredTitle: String) -> Int {
        var score = 0
        if let tty = session.tty, !tty.isEmpty, loweredTitle.contains(tty.lowercased()) {
            score += 10
        }
        if let convTitle = session.conversationTitle, convTitle.count >= 3,
           loweredTitle.contains(convTitle.lowercased()) {
            score += 8
        }
        if let proc = session.processName, proc.count >= 2,
           loweredTitle.contains(proc.lowercased()) {
            score += 7
        }
        switch session.provider {
        case .claude:
            let hasClaudeMarker = loweredTitle.contains("claude")
                || rawTitle.contains("✳")
                || rawTitle.contains("✻")
                || rawTitle.contains("✽")
                || rawTitle.contains("✶")
                || rawTitle.unicodeScalars.contains { $0.value >= 0x2800 && $0.value <= 0x28FF }
            if hasClaudeMarker {
                score += 6
            }
        case .antigravity:
            if loweredTitle.contains("antigravity") || loweredTitle.contains("agy") {
                score += 6
            }
        }
        if let cwd = session.cwd {
            let folder = URL(fileURLWithPath: cwd).lastPathComponent.lowercased()
            if !folder.isEmpty && loweredTitle.contains(folder) {
                score += 4
            }
        }
        return score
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
