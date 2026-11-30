import Foundation

public struct ProviderConfig: Codable, Sendable, Equatable {
    public var skills: [String]
    public var offerSkipPermissions: Bool

    public init(skills: [String], offerSkipPermissions: Bool = false) {
        self.skills = skills
        self.offerSkipPermissions = offerSkipPermissions
    }
}

/// User-editable settings, loaded from ~/.aibar/config.json.
/// Every key is optional so partial configs merge cleanly with defaults.
public struct Config: Codable, Sendable, Equatable {
    public var showUsage: Bool = true
    public var showEscKey: Bool = false
    public var showCloseBox: Bool = false
    public var showControlStrip: Bool = true

    /// Apps that count as a terminal or host IDE running an AI CLI session.
    /// The Touch Bar only takes over while one of these is frontmost.
    public var terminalBundleIDs: [String] = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.github.wez.wezterm",
        "net.kovidgoyal.kitty",
        "com.mitchellh.ghostty",
        "org.alacritty",
        "co.zeit.hyper",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "dev.zed.Zed",
        "com.anthropic.claudefordesktop",
        "com.anthropic.claude-code",
    ]

    public var claude: ProviderConfig = ProviderConfig(
        skills: AIProvider.claude.defaultSkills,
        offerSkipPermissions: false
    )

    public var antigravity: ProviderConfig = ProviderConfig(
        skills: AIProvider.antigravity.defaultSkills,
        offerSkipPermissions: false
    )

    public static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".aibar", isDirectory: true)
    }

    public static var socketPath: String {
        directory.appendingPathComponent("aibar.sock").path
    }

    public static func load(from url: URL? = nil) -> Config {
        let configURL = url ?? directory.appendingPathComponent("config.json")
        guard let data = try? Data(contentsOf: configURL),
              let config = try? JSONDecoder().decode(Config.self, from: data)
        else {
            return Config()
        }
        return config
    }

    public func providerConfig(for provider: AIProvider) -> ProviderConfig {
        switch provider {
        case .claude: return claude
        case .antigravity: return antigravity
        }
    }

    private enum CodingKeys: String, CodingKey {
        case showUsage, showEscKey, showCloseBox, showControlStrip, terminalBundleIDs, claude, antigravity
        // Legacy ClaudeBar top-level keys kept as fallback for Claude config.
        case skills, offerSkipPermissions
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Config()

        showUsage = try c.decodeIfPresent(Bool.self, forKey: .showUsage) ?? defaults.showUsage
        showEscKey = try c.decodeIfPresent(Bool.self, forKey: .showEscKey) ?? defaults.showEscKey
        showCloseBox = try c.decodeIfPresent(Bool.self, forKey: .showCloseBox) ?? defaults.showCloseBox
        showControlStrip = try c.decodeIfPresent(Bool.self, forKey: .showControlStrip) ?? defaults.showControlStrip
        terminalBundleIDs = try c.decodeIfPresent([String].self, forKey: .terminalBundleIDs) ?? defaults.terminalBundleIDs

        let legacySkills = try c.decodeIfPresent([String].self, forKey: .skills)
        let legacySkip = try c.decodeIfPresent(Bool.self, forKey: .offerSkipPermissions)

        let decodedClaude = try c.decodeIfPresent(PartialProviderConfig.self, forKey: .claude)
        claude = ProviderConfig(
            skills: decodedClaude?.skills ?? legacySkills ?? defaults.claude.skills,
            offerSkipPermissions: decodedClaude?.offerSkipPermissions ?? legacySkip ?? defaults.claude.offerSkipPermissions
        )

        let decodedAgy = try c.decodeIfPresent(PartialProviderConfig.self, forKey: .antigravity)
        antigravity = ProviderConfig(
            skills: decodedAgy?.skills ?? defaults.antigravity.skills,
            offerSkipPermissions: decodedAgy?.offerSkipPermissions ?? defaults.antigravity.offerSkipPermissions
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(showUsage, forKey: .showUsage)
        try c.encode(showEscKey, forKey: .showEscKey)
        try c.encode(showCloseBox, forKey: .showCloseBox)
        try c.encode(terminalBundleIDs, forKey: .terminalBundleIDs)
        try c.encode(claude, forKey: .claude)
        try c.encode(antigravity, forKey: .antigravity)
    }
}

private struct PartialProviderConfig: Decodable {
    let skills: [String]?
    let offerSkipPermissions: Bool?
}
