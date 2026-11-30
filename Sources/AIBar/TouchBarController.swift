import AppKit
#if canImport(AIBarCore)
import AIBarCore
#endif

/// Owns the system-modal Touch Bar layouts for Claude Code and Antigravity CLI:
///
///   idle:        [esc] [glyph] [usage]            [skills…] [⚡ skip perms]
///   permission:
///     claude:      [esc] [✳] [message]  [Allow Once] [Always Allow] [Reject]
///     antigravity: [esc] [✦] [message]  [Approve] [Reject]
@MainActor
final class TouchBarController: NSObject, NSTouchBarDelegate {
    enum Mode: Equatable {
        case idle(provider: AIProvider)
        case permission(provider: AIProvider, message: String)

        var provider: AIProvider {
            switch self {
            case let .idle(provider), let .permission(provider, _):
                return provider
            }
        }
    }

    private let config: Config
    private let usageTracker: UsageTracker
    private var presentedBar: NSTouchBar?
    private var mode: Mode = .idle(provider: .claude)
    private var activeSessionID: String?
    private var isWorking: Bool = false

    private var usageLabel: NSTextField?
    private var glyphView: AIGlyphView?

    init(config: Config, usageTracker: UsageTracker) {
        self.config = config
        self.usageTracker = usageTracker
        super.init()
        usageTracker.onUpdate = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updateUsageLabel()
            }
        }
    }

    func show(_ mode: Mode, sessionID: String?, isWorking: Bool) {
        self.activeSessionID = sessionID
        self.isWorking = isWorking
        glyphView?.isWorking = isWorking
        updateUsageLabel()

        // Avoid tearing down and flickering an identical bar layout.
        if presentedBar != nil && mode == self.mode { return }
        self.mode = mode
        dismiss()

        let provider = mode.provider
        let providerConfig = config.providerConfig(for: provider)

        let bar = NSTouchBar()
        bar.delegate = self
        switch mode {
        case .idle:
            var ids: [NSTouchBarItem.Identifier] = []
            if config.showEscKey { ids.append(.escKey) }
            ids.append(.aiGlyph)
            if config.showUsage { ids.append(.usage) }
            ids.append(.flexibleSpace)
            if !providerConfig.skills.isEmpty { ids.append(.skills) }
            if providerConfig.offerSkipPermissions { ids.append(.skipPermissions) }
            bar.defaultItemIdentifiers = ids

        case .permission:
            var ids: [NSTouchBarItem.Identifier] = []
            if config.showEscKey { ids.append(.escKey) }
            ids.append(.aiGlyph)
            ids.append(.permissionMessage)
            ids.append(.flexibleSpace)
            switch provider {
            case .claude:
                ids.append(contentsOf: [.allowOnce, .alwaysAllow, .reject])
            case .antigravity:
                ids.append(contentsOf: [.approveAgy, .reject])
            }
            bar.defaultItemIdentifiers = ids
        }

        SystemModalTouchBar.present(bar, showCloseBox: config.showCloseBox)
        presentedBar = bar
    }

    func dismiss() {
        if let bar = presentedBar {
            SystemModalTouchBar.dismiss(bar)
            presentedBar = nil
            usageLabel = nil
            glyphView = nil
        }
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(
        _ touchBar: NSTouchBar,
        makeItemForIdentifier identifier: NSTouchBarItem.Identifier
    ) -> NSTouchBarItem? {
        let provider = mode.provider

        switch identifier {
        case .escKey:
            return button(identifier, title: "esc", action: #selector(pressEscape))

        case .aiGlyph:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let view = AIGlyphView(
                frame: NSRect(x: 0, y: 0, width: 30, height: 30),
                provider: provider,
                isWorking: isWorking
            )
            glyphView = view
            item.view = view
            return item

        case .usage:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: usageTracker.summary(for: activeSessionID))
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            label.textColor = usageTextColor(for: usageTracker.usage(for: activeSessionID))
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            usageLabel = label
            item.view = label
            return item

        case .skills:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let stack = NSStackView()
            stack.orientation = .horizontal
            stack.spacing = 8
            for skill in config.providerConfig(for: provider).skills {
                let b = NSButton(title: skill, target: self, action: #selector(runSkill(_:)))
                b.bezelColor = NSColor.darkGray
                stack.addArrangedSubview(b)
            }
            item.view = stack
            return item

        case .skipPermissions:
            return button(identifier, title: "⚡ skip perms", action: #selector(startSkipPermissionsSession))

        case .permissionMessage:
            guard case let .permission(_, message) = mode else { return nil }
            let item = NSCustomTouchBarItem(identifier: identifier)
            let label = NSTextField(labelWithString: message)
            label.lineBreakMode = .byTruncatingTail
            label.font = .systemFont(ofSize: 13)
            item.view = label
            return item

        case .allowOnce:
            return button(identifier, title: "Allow Once", action: #selector(allowOnce))

        case .alwaysAllow:
            return button(identifier, title: "Always Allow", action: #selector(alwaysAllow))

        case .approveAgy:
            let item = button(identifier, title: "Approve", action: #selector(approveAntigravity))
            (item.view as? NSButton)?.bezelColor = NSColor(srgbRed: 0.14, green: 0.42, blue: 0.25, alpha: 1)
            return item

        case .reject:
            let item = button(identifier, title: "Reject", action: #selector(reject))
            (item.view as? NSButton)?.bezelColor = NSColor(srgbRed: 0.45, green: 0.15, blue: 0.12, alpha: 1)
            return item

        default:
            return nil
        }
    }

    func refreshUsage() {
        guard presentedBar != nil else { return }
        updateUsageLabel()
    }

    private func updateUsageLabel() {
        let usage = usageTracker.usage(for: activeSessionID)
        let newSummary = usage.summary
        let newColor = usageTextColor(for: usage)
        guard usageLabel?.stringValue != newSummary || usageLabel?.textColor != newColor else {
            return
        }
        usageLabel?.stringValue = newSummary
        usageLabel?.textColor = newColor
        usageLabel?.invalidateIntrinsicContentSize()
    }

    private func usageTextColor(for usage: TokenUsage) -> NSColor {
        guard let lowest = usage.lowestQuotaPercentage else {
            return .secondaryLabelColor
        }
        if lowest <= 10 { return .systemRed }
        if lowest <= 25 { return .systemOrange }
        return .secondaryLabelColor
    }

    private func button(
        _ identifier: NSTouchBarItem.Identifier,
        title: String,
        action: Selector
    ) -> NSCustomTouchBarItem {
        let item = NSCustomTouchBarItem(identifier: identifier)
        item.view = NSButton(title: title, target: self, action: action)
        return item
    }

    // MARK: - Actions

    @objc private func pressEscape() {
        KeySender.tap(KeySender.escape)
    }

    @objc private func runSkill(_ sender: NSButton) {
        KeySender.type(sender.title, pressReturn: true)
    }

    @objc private func startSkipPermissionsSession() {
        // Deliberately omit Return so the user confirms before running unrestricted.
        KeySender.type(mode.provider.skipPermissionsCommand)
    }

    @objc private func allowOnce() {
        KeySender.type("1")
        show(.idle(provider: .claude), sessionID: activeSessionID, isWorking: true)
    }

    @objc private func alwaysAllow() {
        KeySender.type("2")
        show(.idle(provider: .claude), sessionID: activeSessionID, isWorking: true)
    }

    @objc private func approveAntigravity() {
        KeySender.type("y")
        show(.idle(provider: .antigravity), sessionID: activeSessionID, isWorking: true)
    }

    @objc private func reject() {
        switch mode.provider {
        case .claude:
            KeySender.tap(KeySender.escape)
        case .antigravity:
            KeySender.type("n")
        }
        show(.idle(provider: mode.provider), sessionID: activeSessionID, isWorking: false)
    }
}

private extension NSTouchBarItem.Identifier {
    static let escKey = Self("dev.aibar.esc")
    static let aiGlyph = Self("dev.aibar.glyph")
    static let usage = Self("dev.aibar.usage")
    static let skills = Self("dev.aibar.skills")
    static let skipPermissions = Self("dev.aibar.skip-permissions")
    static let permissionMessage = Self("dev.aibar.permission.message")
    static let allowOnce = Self("dev.aibar.permission.allow-once")
    static let alwaysAllow = Self("dev.aibar.permission.always-allow")
    static let approveAgy = Self("dev.aibar.permission.approve-agy")
    static let reject = Self("dev.aibar.permission.reject")
}
