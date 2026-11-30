import Foundation

public enum AIProvider: String, Codable, Sendable, Equatable, CaseIterable {
    case claude
    case antigravity

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity CLI"
        }
    }

    public var shortLabel: String {
        switch self {
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    public var skipPermissionsCommand: String {
        switch self {
        case .claude: return "claude --dangerously-skip-permissions"
        case .antigravity: return "agy --dangerously-skip-permissions"
        }
    }

    public var defaultSkills: [String] {
        switch self {
        case .claude: return ["/code-review", "/simplify", "/init"]
        case .antigravity: return ["/plan", "/compact", "/diff", "/usage"]
        }
    }
}
