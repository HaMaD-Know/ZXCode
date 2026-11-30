import Foundation

public enum BuildPhase: String, Codable, Sendable {
    case idle = "Idle"
    case analyze = "Analyzing Project"
    case configure = "Configuring Build"
    case compile = "Compiling Sources"
    case artifacts = "Collecting Artifacts"
    case package = "Packaging"
    case complete = "Build Succeeded"
    case failed = "Build Failed"
    case cancelled = "Build Cancelled"
}

public struct BuildTarget: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let kind: ProjectKind
    public let entryURL: URL?

    public init(id: String, name: String, kind: ProjectKind, entryURL: URL? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.entryURL = entryURL
    }
}

public struct BuildArtifact: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let kind: String
    public let createdAt: Date

    public var url: URL { URL(fileURLWithPath: path) }

    public init(id: UUID = UUID(), name: String, url: URL, sizeBytes: Int64, kind: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.path = url.path
        self.sizeBytes = sizeBytes
        self.kind = kind
        self.createdAt = createdAt
    }
}

public struct BuildLogEntry: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let level: String
    public let message: String

    public init(id: UUID = UUID(), timestamp: Date = Date(), level: String = "INFO", message: String) {
        self.id = id
        self.timestamp = timestamp
        self.level = level
        self.message = message
    }
}

public struct BuildHistoryRecord: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let projectName: String
    public let targetName: String
    public let configuration: BuildConfiguration
    public let succeeded: Bool
    public let durationMs: Int
    public let errorCount: Int
    public let warningCount: Int
    public let artifactPaths: [String]
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        projectName: String,
        targetName: String,
        configuration: BuildConfiguration,
        succeeded: Bool,
        durationMs: Int,
        errorCount: Int,
        warningCount: Int,
        artifactPaths: [String],
        timestamp: Date = Date()
    ) {
        self.id = id
        self.projectName = projectName
        self.targetName = targetName
        self.configuration = configuration
        self.succeeded = succeeded
        self.durationMs = durationMs
        self.errorCount = errorCount
        self.warningCount = warningCount
        self.artifactPaths = artifactPaths
        self.timestamp = timestamp
    }
}
