import Foundation
import Testing
@testable import AIBarCore

@Suite("AIBarCore Tests")
struct AIBarCoreTests {
    @Test("Config merges partial overrides and legacy Claude keys")
    func configDecoding() throws {
        let legacyJSON = Data(#"""
        {
          "skills": ["/custom"],
          "offerSkipPermissions": false,
          "antigravity": {
            "skills": ["/plan", "/goal"]
          }
        }
        """#.utf8)

        let cfg = try JSONDecoder().decode(Config.self, from: legacyJSON)
        #expect(cfg.showUsage == true)
        #expect(cfg.showEscKey == false)
        #expect(cfg.showCloseBox == false)
        #expect(cfg.showControlStrip == true)
        #expect(cfg.claude.skills == ["/custom"])
        #expect(cfg.claude.offerSkipPermissions == false)
        #expect(cfg.antigravity.skills == ["/plan", "/goal"])
        #expect(cfg.antigravity.offerSkipPermissions == false)

        let noStrip = try JSONDecoder().decode(Config.self, from: Data(#"{"showControlStrip": false}"#.utf8))
        #expect(noStrip.showControlStrip == false)
    }

    @Test("HookEventDecoder decodes Claude Code hook envelope")
    func decodeClaudeHook() {
        let json = Data(#"""
        {
          "provider": "claude",
          "source": "hook",
          "pid": 4321,
          "payload": {
            "hook_event_name": "Notification",
            "session_id": "claude-sess-1",
            "transcript_path": "/tmp/claude.jsonl",
            "cwd": "/Users/test/proj",
            "message": "Claude needs your permission to use Bash"
          }
        }
        """#.utf8)

        let event = HookEventDecoder.decode(from: json)
        #expect(event?.provider == .claude)
        #expect(event?.sessionID == "claude-sess-1")
        #expect(event?.pid == 4321)
        #expect(event?.kind == .permissionRequest(message: "Claude needs your permission to use Bash"))
    }

    @Test("HookEventDecoder decodes Antigravity hook and statusLine envelopes")
    func decodeAntigravityEvents() {
        let preToolJSON = Data(#"""
        {
          "provider": "antigravity",
          "source": "hook",
          "pid": 9001,
          "payload": {
            "hookEventName": "PreToolUse",
            "conversationId": "conv-123",
            "transcriptPath": "/tmp/agy.jsonl",
            "cwd": "/Users/test/proj",
            "toolCall": { "name": "run_command" }
          }
        }
        """#.utf8)

        let preTool = HookEventDecoder.decode(from: preToolJSON)
        #expect(preTool?.provider == .antigravity)
        #expect(preTool?.sessionID == "conv-123")
        #expect(preTool?.kind == .preToolUse(toolName: "run_command"))

        let statusJSON = Data(#"""
        {
          "provider": "antigravity",
          "source": "statusline",
          "pid": 9001,
          "tty": "ttys004",
          "payload": {
            "conversation_id": "",
            "conversation_title": "Refactor auth middleware",
            "product": "antigravity",
            "agent_state": "working",
            "tool_confirmation_pending": true,
            "model": { "id": "gemini-4-hydrogen-high", "display_name": "Gemini 4 Hydrogen (High)" },
            "context_window": {
              "total_input_tokens": 12400,
              "total_output_tokens": 850,
              "used_percentage": 14.2
            },
            "quota": {
              "gemini-weekly": { "remaining_fraction": 0.9378, "reset_in_seconds": 3600 }
            }
          }
        }
        """#.utf8)

        let statusEvent = HookEventDecoder.decode(from: statusJSON)
        #expect(statusEvent?.provider == .antigravity)
        #expect(statusEvent?.sessionID == "antigravity-pid-9001")
        #expect(statusEvent?.tty == "ttys004")
        #expect(statusEvent?.kind == .statusUpdate(StatusUpdate(
            agentState: "working",
            toolConfirmationPending: true,
            modelName: "Gemini 4 Hydrogen (High)",
            conversationTitle: "Refactor auth middleware",
            inputTokens: 12400,
            outputTokens: 850,
            usedPercentage: 14.2,
            quotas: [QuotaBucket(name: "gemini-weekly", remainingPercentage: 93.78, resetInSeconds: 3600)]
        )))

        let claudeStatusJSON = Data(#"""
        {
          "provider": "claude",
          "source": "statusline",
          "pid": 50305,
          "payload": {
            "session_id": "claude-1",
            "context_window": { "total_input_tokens": 5000, "total_output_tokens": 300, "used_percentage": 8.0 },
            "rate_limits": {
              "five_hour": { "used_percentage": 18.0 },
              "seven_day": { "used_percentage": 6.0 }
            }
          }
        }
        """#.utf8)

        let claudeStatus = HookEventDecoder.decode(from: claudeStatusJSON)
        #expect(claudeStatus?.provider == .claude)
        if case let .statusUpdate(update)? = claudeStatus?.kind {
            #expect(update.quotas.count == 2)
            #expect(update.quotas[0].name == "5h")
            #expect(update.quotas[0].remainingPercentage == 82.0)
            #expect(update.quotas[1].name == "7d")
            #expect(update.quotas[1].remainingPercentage == 94.0)
        } else {
            Issue.record("Expected statusUpdate for Claude statusline")
        }
    }

    @Test("SessionStore auto-switches between concurrent Claude and Antigravity sessions without stealing focus")
    func windowTitleAutoSwitch() {
        let store = SessionStore()

        store.apply(NormalizedEvent(
            provider: .claude,
            kind: .sessionStart,
            sessionID: "claude-1",
            cwd: "/Users/test/Developer",
            pid: 101,
            tty: "ttys001",
            processName: "2.1.332"
        ))
        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(
                agentState: "idle",
                conversationTitle: "Build Touch Bar"
            )),
            sessionID: "agy-1",
            cwd: "/Users/test/Developer",
            pid: 102,
            tty: "ttys002",
            processName: "agy"
        ))

        #expect(store.activeSessionID == "agy-1")

        // Switch to Claude tab even when processName is versioned binary (2.1.332) or braille spinner
        #expect(store.selectBestMatch(forWindowTitle: "Developer — 2.1.332 — 120×30") == true)
        #expect(store.activeSessionID == "claude-1")

        // Background Antigravity statusUpdate must NOT steal activeSessionID back from Claude
        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(agentState: "working")),
            sessionID: "agy-1",
            pid: 102
        ))
        #expect(store.activeSessionID == "claude-1")

        // Switch back to Antigravity tab -> matches conversation title / provider
        #expect(store.selectBestMatch(forWindowTitle: "Developer — Build Touch Bar (agy)") == true)
        #expect(store.activeSessionID == "agy-1")

        // Ambiguous title with no distinguishing signal does not thrash active session
        #expect(store.selectBestMatch(forWindowTitle: "Terminal") == false)
        #expect(store.activeSessionID == "agy-1")

        // Second Claude tab in the same folder: tie between same-provider Claude sessions
        // must still switch away from Antigravity when clicking a Claude tab.
        store.apply(NormalizedEvent(
            provider: .claude,
            kind: .sessionStart,
            sessionID: "claude-2",
            cwd: "/Users/test/Developer",
            pid: 103,
            tty: "ttys003",
            processName: "claude"
        ))
        #expect(store.selectBestMatch(forWindowTitle: "Developer — agy — 120×30") == true)
        #expect(store.activeSessionID == "agy-1")
        #expect(store.selectBestMatch(forWindowTitle: "Developer — ✳ Claude Code — claude — 120×30") == true)
        #expect(store.sessions[store.activeSessionID ?? ""]?.provider == .claude)
    }

    @Test("SessionStore merges provisional PID session and tracks permission state")
    func sessionLifecycle() {
        let store = SessionStore()

        // 1. StatusLine arrives before first prompt (empty conversation_id)
        let early = NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(agentState: "idle", modelName: "Gemini 4")),
            sessionID: "antigravity-pid-777",
            cwd: "/Users/test/app",
            pid: 777
        )
        store.apply(early)
        #expect(store.sessions.count == 1)
        #expect(store.activeSession?.id == "antigravity-pid-777")

        // 2. PreToolUse arrives with real conversationId -> merges provisional session
        let preTool = NormalizedEvent(
            provider: .antigravity,
            kind: .preToolUse(toolName: "run_command"),
            sessionID: "conv-real",
            transcriptPath: "/tmp/transcript.jsonl",
            pid: 777
        )
        store.apply(preTool)
        #expect(store.sessions.count == 1)
        #expect(store.activeSession?.id == "conv-real")
        #expect(store.activeSession?.cwd == "/Users/test/app")
        #expect(store.activeSession?.lastToolName == "run_command")

        // 3. StatusLine reports tool_confirmation_pending = true
        let pending = NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(agentState: "reviewing", toolConfirmationPending: true)),
            sessionID: "conv-real",
            pid: 777
        )
        store.apply(pending)
        #expect(store.activeSession?.pendingPermissionMessage == "Antigravity: allow run_command?")
        #expect(store.activeSession?.lastTurnCompletedAt == nil)

        // 4. Transition from working -> idle marks completion for mascot celebration, then new turn clears it
        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(agentState: "working")),
            sessionID: "conv-real",
            pid: 777
        ))
        #expect(store.activeSession?.isWorking == true)
        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .statusUpdate(StatusUpdate(agentState: "idle")),
            sessionID: "conv-real",
            pid: 777
        ))
        #expect(store.activeSession?.isWorking == false)
        #expect(store.activeSession?.lastTurnCompletedAt != nil)

        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .turnStart,
            sessionID: "conv-real",
            pid: 777
        ))
        #expect(store.activeSession?.lastTurnCompletedAt == nil)
        store.apply(NormalizedEvent(
            provider: .antigravity,
            kind: .turnEnd,
            sessionID: "conv-real",
            pid: 777
        ))
        #expect(store.activeSession?.lastTurnCompletedAt != nil)

        // 5. Process exits -> pruned cleanly
        let pruned = store.pruneDeadProcesses { $0 != 777 }
        #expect(pruned == true)
        #expect(store.isEmpty == true)
    }

    @Test("ClaudeSessionDiscovery reads live ~/.claude/sessions JSON files and resolves transcripts")
    func claudeSessionDiscovery() throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("aibar-discovery-\(UUID().uuidString)", isDirectory: true)
        let sessionsDir = tmp.appendingPathComponent("sessions", isDirectory: true)
        let projectsDir = tmp.appendingPathComponent("projects/-Users-test-proj", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projectsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let liveJSON = Data(#"""
        {"pid":50305,"sessionId":"sess-live","cwd":"/Users/test/proj","status":"idle"}
        """#.utf8)
        let deadJSON = Data(#"""
        {"pid":99999,"sessionId":"sess-dead","cwd":"/Users/test/proj","status":"idle"}
        """#.utf8)
        try liveJSON.write(to: sessionsDir.appendingPathComponent("50305.json"))
        try deadJSON.write(to: sessionsDir.appendingPathComponent("99999.json"))
        try Data().write(to: projectsDir.appendingPathComponent("sess-live.jsonl"))

        let found = ClaudeSessionDiscovery.discover(
            sessionsDirectory: sessionsDir,
            projectsDirectory: tmp.appendingPathComponent("projects", isDirectory: true),
            isAlive: { $0 == 50305 }
        )

        #expect(found.count == 1)
        #expect(found[0].sessionID == "sess-live")
        #expect(found[0].pid == 50305)
        #expect(found[0].transcriptPath?.hasSuffix("sess-live.jsonl") == true)

        let store = SessionStore()
        store.apply(NormalizedEvent(provider: .antigravity, kind: .sessionStart, sessionID: "agy-1", cwd: "/Users/test/proj", pid: 100))
        store.registerDiscoveredClaudeSession(found[0])
        // Discovery does not steal active focus from existing session
        #expect(store.activeSessionID == "agy-1")
        // Switching to the Claude tab matches the discovered session cleanly
        #expect(store.selectBestMatch(forWindowTitle: "~/proj — ✳ Claude Code — claude") == true)
        #expect(store.activeSessionID == "sess-live")
    }

    @Test("UsageTracker parses Claude and Antigravity transcript chunks")
    func transcriptParsing() {
        let claudeLines = Data("""
        {"type":"user","message":{"role":"user"}}
        {"type":"assistant","message":{"usage":{"input_tokens":100,"cache_read_input_tokens":400,"cache_creation_input_tokens":50,"output_tokens":25}}}
        """.utf8)
        let claudeUsage = UsageTracker.parseTranscriptChunk(claudeLines, provider: .claude)
        #expect(claudeUsage.inputTokens == 550)
        #expect(claudeUsage.outputTokens == 25)

        let agyLines = Data("""
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT"}
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","input_tokens":1200,"cache_read_tokens":800,"output_tokens":150}
        """.utf8)
        let agyUsage = UsageTracker.parseTranscriptChunk(agyLines, provider: .antigravity)
        #expect(agyUsage.inputTokens == 2000)
        #expect(agyUsage.outputTokens == 150)
        #expect(agyUsage.summary == "▲ 2.0k ▼ 150")

        let tracker = UsageTracker()
        tracker.updateDirect(
            sessionID: "s1",
            inputTokens: 12_400,
            outputTokens: 850,
            usedPercentage: 14.24,
            quotas: [
                QuotaBucket(name: "5h", remainingPercentage: 82.34),
                QuotaBucket(name: "7d", remainingPercentage: 94.56),
            ]
        )
        #expect(tracker.summary(for: "s1") == "▲ 12.4k ▼ 850 · 14.24% · 5h 82.34% · 7d 94.56%")

        // Even with >2 model buckets, both 5h and 7d windows are extracted with human-readable reset diff
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        tracker.updateDirect(
            sessionID: "s2",
            inputTokens: 5_000,
            outputTokens: 400,
            usedPercentage: 6.5,
            quotas: [
                QuotaBucket(name: "gemini-pro", remainingPercentage: 75.12, resetInSeconds: 14_400),
                QuotaBucket(name: "gemini-flash", remainingPercentage: 98.40, resetInSeconds: 14_400),
                QuotaBucket(name: "gemini-weekly", remainingPercentage: 93.78, resetInSeconds: 560_580),
            ],
            at: t0
        )
        #expect(tracker.summary(for: "s2", at: t0) == "▲ 5.0k ▼ 400 · 6.50% · 5h 75.12% (4h 0m) · 7d 93.78% (6d 11h)")

        // Countdown ticks down automatically over elapsed time even without new events
        let tLater = t0.addingTimeInterval(900) // +15m
        #expect(tracker.summary(for: "s2", at: tLater) == "▲ 5.0k ▼ 400 · 6.50% · 5h 75.12% (3h 45m) · 7d 93.78% (6d 11h)")

        #expect(TokenUsage.formatResetDuration(0) == "0m")
        #expect(TokenUsage.formatResetDuration(45) == "<1m")
        #expect(TokenUsage.formatResetDuration(60) == "1m")
    }
}
