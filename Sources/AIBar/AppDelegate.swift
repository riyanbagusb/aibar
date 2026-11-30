import AppKit
import ApplicationServices
#if canImport(AIBarCore)
import AIBarCore
#endif

/// Coordinates hook/statusLine events over the Unix socket, active session state,
/// terminal focus tracking, and the system-modal Touch Bar.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let config = Config.load()
    private let sessionStore = SessionStore()
    private let usageTracker = UsageTracker()
    private lazy var touchBarController = TouchBarController(config: config, usageTracker: usageTracker)

    private var socketServer: HookSocketServer?
    private var statusItem: NSStatusItem?
    private var livenessTimer: Timer?
    private var focusSyncTimer: Timer?
    private var previewExpiryTimer: Timer?
    private var doneExpiryTimer: Timer?
    private var axObserver: AXObserver?
    private var observedPID: pid_t?
    private var terminalIsFrontmost = false
    private var touchBarPaused = false
    private var frontmostAppPID: pid_t?
    private var lastObservedWindowTitle: String?
    private var previewState: (provider: AIProvider, mood: MascotMood, until: Date)?

    private static let doneHoldDuration: TimeInterval = 12

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMenuBarItem()
        KeySender.ensureTrusted()

        touchBarController.onTrayTap = { [weak self] in
            self?.activateSessionTerminalOrPreview()
        }

        try? FileManager.default.createDirectory(
            at: Config.directory,
            withIntermediateDirectories: true
        )

        let server = HookSocketServer(path: Config.socketPath) { [weak self] data in
            Task { @MainActor [weak self] in
                self?.handleHookPayload(data)
            }
        }
        do {
            try server.start()
            socketServer = server
        } catch {
            NSLog("AIBar: could not open hook socket — \(error.localizedDescription)")
        }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(
            self,
            selector: #selector(frontmostAppChanged(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        if let frontmost = NSWorkspace.shared.frontmostApplication {
            terminalIsFrontmost = isTerminal(frontmost)
            frontmostAppPID = frontmost.processIdentifier
        }
        discoverLiveClaudeSessions()
        syncTimers()
        syncAXObserver()
        refreshTouchBar()
    }

    func applicationWillTerminate(_ notification: Notification) {
        livenessTimer?.invalidate()
        focusSyncTimer?.invalidate()
        previewExpiryTimer?.invalidate()
        doneExpiryTimer?.invalidate()
        tearDownAXObserver()
        usageTracker.stop()
        socketServer?.stop()
    }

    // MARK: - Hook & StatusLine Events

    private func handleHookPayload(_ data: Data) {
        guard let event = HookEventDecoder.decode(from: data) else {
            return
        }

        let previousIDs = Set(sessionStore.sessions.keys)
        let updated = sessionStore.apply(event)

        // Clean up usage cursors for removed or merged sessions.
        let currentIDs = Set(sessionStore.sessions.keys)
        for removedID in previousIDs.subtracting(currentIDs) {
            usageTracker.removeSession(removedID)
        }

        if let session = updated {
            if case let .statusUpdate(status) = event.kind {
                usageTracker.updateDirect(
                    sessionID: session.id,
                    inputTokens: status.inputTokens,
                    outputTokens: status.outputTokens,
                    usedPercentage: status.usedPercentage,
                    quotas: status.quotas
                )
            }
            if let transcript = session.transcriptPath {
                usageTracker.watch(
                    sessionID: session.id,
                    transcriptPath: transcript,
                    provider: session.provider
                )
            }
        }

        syncTimers()
        if !syncActiveSessionWithFrontmostWindow(force: currentIDs != previousIDs) {
            refreshTouchBar()
        }
    }

    private func syncTimers() {
        if sessionStore.isEmpty && !terminalIsFrontmost {
            livenessTimer?.invalidate()
            livenessTimer = nil
        } else if livenessTimer == nil {
            livenessTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.checkProcessLiveness()
                }
            }
        }

        if terminalIsFrontmost && sessionStore.sessions.count > 1 {
            syncAXObserver()
            if focusSyncTimer == nil {
                focusSyncTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.syncAXObserver()
                        self?.syncActiveSessionWithFrontmostWindow()
                    }
                }
            }
        } else {
            focusSyncTimer?.invalidate()
            focusSyncTimer = nil
            lastObservedWindowTitle = nil
            tearDownAXObserver()
        }
    }

    private func checkProcessLiveness() {
        var changed = discoverLiveClaudeSessions()
        let before = Set(sessionStore.sessions.keys)
        if sessionStore.pruneDeadProcesses(isAlive: { pid in
            Darwin.kill(pid, 0) == 0 || errno == EPERM
        }) {
            changed = true
            for removed in before.subtracting(sessionStore.sessions.keys) {
                usageTracker.removeSession(removed)
            }
        }
        if terminalIsFrontmost && !touchBarPaused {
            touchBarController.refreshUsage()
        }
        guard changed else { return }
        syncTimers()
        if !syncActiveSessionWithFrontmostWindow(force: true) {
            refreshTouchBar()
        }
    }

    @discardableResult
    private func discoverLiveClaudeSessions() -> Bool {
        let discovered = ClaudeSessionDiscovery.discover { pid in
            Darwin.kill(pid, 0) == 0 || errno == EPERM
        }
        var added = false
        for item in discovered where sessionStore.sessions[item.sessionID] == nil {
            if let state = sessionStore.registerDiscoveredClaudeSession(item) {
                added = true
                if let transcript = state.transcriptPath {
                    usageTracker.watch(
                        sessionID: state.id,
                        transcriptPath: transcript,
                        provider: .claude
                    )
                }
            }
        }
        return added
    }

    // MARK: - Frontmost App & Tab Tracking

    @objc private func frontmostAppChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
            return
        }
        terminalIsFrontmost = isTerminal(app)
        frontmostAppPID = app.processIdentifier
        lastObservedWindowTitle = nil
        if terminalIsFrontmost {
            discoverLiveClaudeSessions()
        }
        syncTimers()
        syncAXObserver()
        syncActiveSessionWithFrontmostWindow(force: true)
        refreshTouchBar(forcePresent: terminalIsFrontmost)
    }

    private func syncAXObserver() {
        guard terminalIsFrontmost,
              sessionStore.sessions.count > 1,
              AXIsProcessTrusted(),
              let pid = frontmostAppPID else {
            tearDownAXObserver()
            return
        }
        if observedPID == pid && axObserver != nil { return }
        tearDownAXObserver()

        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
            Task { @MainActor in
                delegate.syncActiveSessionWithFrontmostWindow()
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else {
            return
        }

        let appElement = AXUIElementCreateApplication(pid)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let notifications = [
            kAXTitleChangedNotification as CFString,
            kAXFocusedWindowChangedNotification as CFString,
            kAXSelectedChildrenChangedNotification as CFString,
        ]
        for notif in notifications {
            AXObserverAddNotification(observer, appElement, notif, selfPtr)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        axObserver = observer
        observedPID = pid
    }

    private func tearDownAXObserver() {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        axObserver = nil
        observedPID = nil
    }

    @discardableResult
    private func syncActiveSessionWithFrontmostWindow(force: Bool = false) -> Bool {
        guard terminalIsFrontmost,
              sessionStore.sessions.count > 1,
              let pid = frontmostAppPID,
              let title = focusedWindowTitle(for: pid) else {
            return false
        }
        guard force || title != lastObservedWindowTitle else { return false }
        lastObservedWindowTitle = title

        if sessionStore.selectBestMatch(forWindowTitle: title) {
            refreshTouchBar()
            return true
        }
        return false
    }

    private func focusedWindowTitle(for pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let appElement = AXUIElementCreateApplication(pid)
        var focusedWindowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            appElement,
            kAXFocusedWindowAttribute as CFString,
            &focusedWindowRef
        ) == .success, let windowElement = focusedWindowRef else {
            return nil
        }
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            windowElement as! AXUIElement,
            kAXTitleAttribute as CFString,
            &titleRef
        ) == .success else {
            return nil
        }
        return titleRef as? String
    }

    private func isTerminal(_ app: NSRunningApplication) -> Bool {
        guard let bundleID = app.bundleIdentifier else { return false }
        return config.terminalBundleIDs.contains(bundleID)
    }

    // MARK: - Touch Bar State

    private func refreshTouchBar(forcePresent: Bool = false) {
        touchBarController.setTrayPresence(!sessionStore.isEmpty && !touchBarPaused)

        if let preview = previewState, Date() < preview.until, !touchBarPaused {
            touchBarController.show(
                .idle(provider: preview.provider),
                sessionID: sessionStore.activeSessionID,
                mood: preview.mood,
                forcePresent: forcePresent
            )
            return
        } else if previewState != nil {
            previewState = nil
        }

        guard !touchBarPaused, terminalIsFrontmost, let session = sessionStore.activeSession else {
            touchBarController.dismiss()
            return
        }

        let mood = currentMood(for: session)
        scheduleDoneExpiryIfNeeded(for: session, mood: mood)

        if let message = session.pendingPermissionMessage {
            touchBarController.show(
                .permission(provider: session.provider, message: message),
                sessionID: session.id,
                mood: mood,
                forcePresent: forcePresent
            )
        } else {
            touchBarController.show(
                .idle(provider: session.provider),
                sessionID: session.id,
                mood: mood,
                forcePresent: forcePresent
            )
        }
    }

    private func currentMood(for session: SessionState) -> MascotMood {
        if session.pendingPermissionMessage != nil { return .waiting }
        if session.isWorking { return .working }
        if let doneAt = session.lastTurnCompletedAt,
           Date().timeIntervalSince(doneAt) < Self.doneHoldDuration {
            return .done
        }
        return .idle
    }

    private func scheduleDoneExpiryIfNeeded(for session: SessionState, mood: MascotMood) {
        doneExpiryTimer?.invalidate()
        doneExpiryTimer = nil
        guard mood == .done, let doneAt = session.lastTurnCompletedAt else { return }
        let remaining = Self.doneHoldDuration - Date().timeIntervalSince(doneAt)
        guard remaining > 0 else { return }
        doneExpiryTimer = Timer.scheduledTimer(withTimeInterval: remaining + 0.05, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshTouchBar()
            }
        }
    }

    private func activateSessionTerminalOrPreview() {
        touchBarPaused = false
        if !terminalIsFrontmost {
            let runningTerminals = NSWorkspace.shared.runningApplications.filter {
                isTerminal($0) && !$0.isHidden
            }
            if let terminal = runningTerminals.first ?? NSWorkspace.shared.runningApplications.first(where: { isTerminal($0) }) {
                terminal.activate(options: [.activateAllWindows])
                terminalIsFrontmost = true
                frontmostAppPID = terminal.processIdentifier
            }
        }
        refreshTouchBar(forcePresent: true)
    }

    // MARK: - Menu Bar

    private func setUpMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let image = Self.menuBarTemplateIcon()
        image.isTemplate = true
        item.button?.image = image
        item.button?.setAccessibilityTitle("AIBar")

        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    private static func menuBarTemplateIcon() -> NSImage {
        NSImage(size: NSSize(width: 18, height: 14), flipped: false) { _ in
            NSColor.black.setStroke()
            let rail = NSBezierPath(roundedRect: NSRect(x: 1, y: 2.25, width: 16, height: 9.5), xRadius: 2.8, yRadius: 2.8)
            rail.lineWidth = 1.4
            rail.stroke()

            NSColor.black.setFill()
            // Left active pill + middle progress bar + right action dot matching AppIcon geometry
            NSBezierPath(roundedRect: NSRect(x: 2.8, y: 4.2, width: 3.4, height: 5.6), xRadius: 1.0, yRadius: 1.0).fill()
            NSBezierPath(roundedRect: NSRect(x: 7.4, y: 6.2, width: 4.4, height: 1.6), xRadius: 0.8, yRadius: 0.8).fill()
            NSBezierPath(roundedRect: NSRect(x: 12.8, y: 4.2, width: 2.4, height: 5.6), xRadius: 0.9, yRadius: 0.9).fill()
            return true
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !AXIsProcessTrusted() {
            let axItem = NSMenuItem(
                title: "⚠ Accessibility Needed for Tab Switch & Keys",
                action: #selector(requestAccessibility),
                keyEquivalent: ""
            )
            axItem.target = self
            menu.addItem(axItem)
            menu.addItem(.separator())
        }

        if sessionStore.isEmpty {
            menu.addItem(NSMenuItem(
                title: "AIBar is watching for Claude & Antigravity sessions",
                action: nil,
                keyEquivalent: ""
            ))
        } else {
            menu.addItem(NSMenuItem(
                title: "Active sessions (\(sessionStore.sessions.count))",
                action: nil,
                keyEquivalent: ""
            ))
            for session in sessionStore.sessions.values.sorted(by: { $0.id < $1.id }) {
                let folder = session.cwd.map { URL(fileURLWithPath: $0).lastPathComponent } ?? session.id
                let detail = session.conversationTitle ?? session.modelName
                let suffix = detail.map { " · \($0)" } ?? ""
                let title = "\(session.provider.shortLabel): \(folder)\(suffix)"
                let item = NSMenuItem(title: title, action: #selector(selectSession(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = session.id
                item.state = (session.id == sessionStore.activeSessionID) ? .on : .off
                menu.addItem(item)
            }

            let activeUsage = usageTracker.usage(for: sessionStore.activeSessionID)
            if !activeUsage.quotas.isEmpty {
                menu.addItem(.separator())
                menu.addItem(NSMenuItem(title: "Quota", action: nil, keyEquivalent: ""))
                for bucket in activeUsage.quotas {
                    let pct = String(format: "%.2f%%", bucket.remainingPercentage)
                    let resetSuffix = bucket.resetInSeconds.map { " (resets in \(TokenUsage.formatResetDuration($0)))" } ?? ""
                    let qItem = NSMenuItem(
                        title: "  \(bucket.name): \(pct) left\(resetSuffix)",
                        action: nil,
                        keyEquivalent: ""
                    )
                    menu.addItem(qItem)
                }
            }
        }

        menu.addItem(.separator())

        let pauseTitle = touchBarPaused ? "Resume Touch Bar" : "Pause Touch Bar"
        let pauseItem = NSMenuItem(
            title: pauseTitle,
            action: #selector(toggleTouchBarPaused),
            keyEquivalent: ""
        )
        pauseItem.target = self
        menu.addItem(pauseItem)

        let previewSubmenu = NSMenu()
        for provider in AIProvider.allCases {
            for mood in MascotMood.allCases {
                let item = NSMenuItem(
                    title: "\(provider.displayName): \(mood.menuTitle)",
                    action: #selector(previewAnimation(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = "\(provider.rawValue):\(mood.rawValue)"
                previewSubmenu.addItem(item)
            }
            if provider == .claude {
                previewSubmenu.addItem(.separator())
            }
        }
        let previewRoot = NSMenuItem(title: "Preview animation", action: nil, keyEquivalent: "")
        menu.setSubmenu(previewSubmenu, for: previewRoot)
        menu.addItem(previewRoot)

        let configItem = NSMenuItem(
            title: "Open Config Folder (~/.aibar)",
            action: #selector(openConfigFolder),
            keyEquivalent: ""
        )
        configItem.target = self
        menu.addItem(configItem)

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(
            title: "Quit AIBar",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
    }

    @objc private func requestAccessibility() {
        KeySender.ensureTrusted()
    }

    @objc private func toggleTouchBarPaused() {
        touchBarPaused.toggle()
        refreshTouchBar()
    }

    @objc private func selectSession(_ sender: NSMenuItem) {
        guard let sessionID = sender.representedObject as? String else { return }
        sessionStore.selectSession(id: sessionID)
        refreshTouchBar()
    }

    @objc private func previewAnimation(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String else { return }
        let parts = raw.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let provider = AIProvider(rawValue: parts[0]),
              let mood = MascotMood(rawValue: parts[1]) else { return }
        let duration: TimeInterval = (mood == .done) ? 14 : 10
        touchBarPaused = false
        previewState = (provider: provider, mood: mood, until: Date().addingTimeInterval(duration))
        previewExpiryTimer?.invalidate()
        previewExpiryTimer = Timer.scheduledTimer(withTimeInterval: duration + 0.05, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.previewState = nil
                self?.refreshTouchBar()
            }
        }
        refreshTouchBar(forcePresent: true)
        touchBarController.restartMascotAnimation()
    }

    @objc private func openConfigFolder() {
        NSWorkspace.shared.open(Config.directory)
    }
}
