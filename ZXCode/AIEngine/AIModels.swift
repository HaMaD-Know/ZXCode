import Foundation

public enum AIProviderKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case openAI = "OpenAI"
    case gemini = "Google Gemini"
    case anthropic = "Anthropic"
    case openRouter = "OpenRouter"
    case custom = "Custom OpenAI-Compatible"

    public var id: String { rawValue }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .custom: return "http://localhost:11434/v1"
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .anthropic: return "claude-3-5-sonnet-latest"
        case .openRouter: return "openai/gpt-4o-mini"
        case .custom: return "qwen2.5-coder"
        }
    }

    public var keychainAccountKey: String {
        "ai.apikey.\(rawValue.lowercased().replacingOccurrences(of: " ", with: "_"))"
    }
}

public struct AIProviderConfig: Codable, Equatable, Sendable {
    public var provider: AIProviderKind
    public var baseURL: String
    public var model: String
    public var temperature: Double

    public init(
        provider: AIProviderKind = .openAI,
        baseURL: String? = nil,
        model: String? = nil,
        temperature: Double = 0.2
    ) {
        self.provider = provider
        self.baseURL = baseURL ?? provider.defaultBaseURL
        self.model = model ?? provider.defaultModel
        self.temperature = temperature
    }
}

public enum AIChatRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

public struct AIChatMessage: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let role: AIChatRole
    public let text: String
    public let timestamp: Date

    public init(id: UUID = UUID(), role: AIChatRole, text: String, timestamp: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.timestamp = timestamp
    }
}

public enum AIQuickAction: String, CaseIterable, Identifiable, Sendable {
    case explainCode = "Explain Code"
    case findBugs = "Find Bugs"
    case suggestFixes = "Suggest Fixes"
    case generateFunction = "Generate Function"
    case explainCompilerError = "Explain Compiler Error"
    case analyzeBuildLog = "Analyze Build Log"
    case optimize = "Suggest Optimizations"
    case refactor = "Refactor Code"
    case reviewArchitecture = "Review Architecture"

    public var id: String { rawValue }
}

public enum ProposedChangeStatus: String, Sendable {
    case pending = "Pending Review"
    case approved = "Approved"
    case rejected = "Rejected"
    case applied = "Applied"
    case reverted = "Reverted"
}

public struct AIProposedChange: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let relativePath: String
    public let targetURL: URL
    public let originalContent: String
    public let proposedContent: String
    public let summary: String
    public var status: ProposedChangeStatus

    public init(
        id: UUID = UUID(),
        relativePath: String,
        targetURL: URL,
        originalContent: String,
        proposedContent: String,
        summary: String,
        status: ProposedChangeStatus = .pending
    ) {
        self.id = id
        self.relativePath = relativePath
        self.targetURL = targetURL
        self.originalContent = originalContent
        self.proposedContent = proposedContent
        self.summary = summary
        self.status = status
    }

    public var unifiedDiffPreview: String {
        let oldLines = originalContent.components(separatedBy: .newlines)
        let newLines = proposedContent.components(separatedBy: .newlines)
        let diff = newLines.difference(from: oldLines)
        var lines: [String] = ["--- a/\(relativePath)", "+++ b/\(relativePath)"]
        for change in diff {
            switch change {
            case .remove(let offset, let elem, _):
                lines.append("-\(offset + 1): \(elem)")
            case .insert(let offset, let elem, _):
                lines.append("+\(offset + 1): \(elem)")
            }
        }
        if lines.count == 2 {
            lines.append("(No textual line differences)")
        }
        return lines.joined(separator: "\n")
    }
}
