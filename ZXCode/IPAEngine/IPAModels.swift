import Foundation

public struct MachOArchitectureInfo: Equatable, Sendable {
    public let isValidMachO: Bool
    public let isFatBinary: Bool
    public let is64Bit: Bool
    public let architectures: [String]
    public let summary: String

    public var supportsARM64Device: Bool {
        architectures.contains("arm64") || architectures.contains("arm64e")
    }
}

public enum SignatureStatus: Equatable, Sendable {
    case unsigned
    case signed(hasCodeResources: Bool, hasProvisioningProfile: Bool, summary: String)

    public var isUnsigned: Bool {
        if case .unsigned = self { return true }
        return false
    }

    public var descriptionText: String {
        switch self {
        case .unsigned:
            return "Unsigned (no _CodeSignature/CodeResources or embedded.mobileprovision)"
        case .signed(_, _, let summary):
            return summary
        }
    }
}

public struct FrameworkInspectionItem: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let kind: String
    public let hasExecutableBinary: Bool
}

public struct AppBundleInspection: Equatable, Sendable {
    public let appURL: URL
    public let appName: String
    public let bundleIdentifier: String
    public let version: String
    public let buildNumber: String
    public let minimumOSVersion: String
    public let executableName: String
    public let executableExists: Bool
    public let machOInfo: MachOArchitectureInfo
    public let infoPlistErrors: [String]
    public let infoPlistWarnings: [String]
    public let resourceIssues: [String]
    public let frameworks: [FrameworkInspectionItem]
    public let entitlementsSummary: [String]
    public let signatureStatus: SignatureStatus
    public let totalSizeBytes: Int64

    public var isPackageable: Bool {
        infoPlistErrors.isEmpty && executableExists
    }
}

public struct IPABuildResult: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let ipaURL: URL
    public let fileSizeBytes: Int64
    public let sha256Hex: String
    public let entryCount: Int
    public let durationMs: Int
    public let inspection: AppBundleInspection
    public let logs: [String]
    public let warnings: [String]
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        ipaURL: URL,
        fileSizeBytes: Int64,
        sha256Hex: String,
        entryCount: Int,
        durationMs: Int,
        inspection: AppBundleInspection,
        logs: [String],
        warnings: [String],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.ipaURL = ipaURL
        self.fileSizeBytes = fileSizeBytes
        self.sha256Hex = sha256Hex
        self.entryCount = entryCount
        self.durationMs = durationMs
        self.inspection = inspection
        self.logs = logs
        self.warnings = warnings
        self.createdAt = createdAt
    }
}

public struct IPABuildHistoryItem: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let appName: String
    public let bundleIdentifier: String
    public let version: String
    public let ipaPath: String
    public let fileSizeBytes: Int64
    public let sha256Hex: String
    public let isUnsigned: Bool
    public let createdAt: Date
}
