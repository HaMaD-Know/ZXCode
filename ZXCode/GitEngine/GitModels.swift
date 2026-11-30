import Foundation

public struct GitStatusItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(path)-\(isStaged)" }
    public let path: String
    public let statusLabel: String
    public let isStaged: Bool
    public let isUntracked: Bool
}

public struct GitCommitItem: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let shortHash: String
    public let message: String
    public let authorName: String
    public let authorEmail: String
    public let date: Date
}

public struct GitBranchItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let isCurrent: Bool
    public let isRemote: Bool
}

public struct GitConflictItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { fileURL.path }
    public let fileURL: URL
    public let relativePath: String
    public let conflictCount: Int
}
