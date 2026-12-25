import Foundation

/// The four AI agent providers represented in the 4 equal sectors of the semicircle orb.
public enum AgentProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex
    case claude
    case gemini
    case antigravity

    public var id: String { rawValue }

    /// Provider identifier passed to `codexbar usage --provider <id> --json`.
    public var cliProviderName: String {
        switch self {
        case .codex: return "codex"
        case .claude: return "claude"
        case .gemini: return "gemini"
        case .antigravity: return "antigravity"
        }
    }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .antigravity: return "Antigravity"
        }
    }

    public var subtitle: String {
        switch self {
        case .codex: return "OpenAI Codex"
        case .claude: return "Anthropic Claude"
        case .gemini: return "Gemini App"
        case .antigravity: return "Google Antigravity"
        }
    }

    /// All 4 providers are enabled for local detection; Claude strictly uses CLI mode (never browser cookies).
    public var isEnabledByDefault: Bool {
        true
    }

    /// Conservative default polling interval (seconds) to avoid aggressive polling / anti-abuse triggers.
    public var recommendedRefreshInterval: TimeInterval {
        switch self {
        case .antigravity, .codex, .claude:
            return 300 // 5 min (local CLI / OAuth)
        case .gemini:
            return 900 // 15 min (web cookie source — conservative)
        }
    }

    /// Whether this provider relies on browser cookies rather than local CLI / OAuth credentials.
    public var usesBrowserCookies: Bool {
        switch self {
        case .gemini:
            return true
        case .codex, .antigravity, .claude:
            return false
        }
    }
}
