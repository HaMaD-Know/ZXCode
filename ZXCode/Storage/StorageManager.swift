import Foundation

public struct StorageSummary: Equatable, Sendable {
    public let projectsBytes: Int64
    public let tempBuildBytes: Int64
    public let availableDeviceBytes: Int64
    public let projectCount: Int

    public static let empty = StorageSummary(projectsBytes: 0, tempBuildBytes: 0, availableDeviceBytes: 0, projectCount: 0)
}

@MainActor
public final class StorageManager: ObservableObject {
    public static let shared = StorageManager()

    @Published public private(set) var summary: StorageSummary = .empty

    public let projectsDirectory: URL
    public let tempBuildDirectory: URL
    public let ipaExportsDirectory: URL

    private var activeScopedURLs: [URL] = []

    public init(baseDocumentsURL: URL? = nil, baseCachesURL: URL? = nil) {
        let fm = FileManager.default
        let docs = baseDocumentsURL ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let caches = baseCachesURL ?? fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]

        self.projectsDirectory = docs.appendingPathComponent("ZXCodeProjects", isDirectory: true)
        self.ipaExportsDirectory = docs.appendingPathComponent("ZXCodeIPAs", isDirectory: true)
        self.tempBuildDirectory = caches.appendingPathComponent("ZXCodeBuildTemp", isDirectory: true)

        try? fm.createDirectory(at: projectsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: ipaExportsDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: tempBuildDirectory, withIntermediateDirectories: true)
        refreshSummary()
    }

    public func refreshSummary() {
        let projectsDir = projectsDirectory
        let tempDir = tempBuildDirectory
        let projectsBytes = Self.directorySize(at: projectsDir)
        let tempBytes = Self.directorySize(at: tempDir)
        let freeBytes = Self.availableDiskSpace(at: projectsDir)
        let projectFolders = (try? FileManager.default.contentsOfDirectory(
            at: projectsDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ))?.filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
        }.count ?? 0

        summary = StorageSummary(
            projectsBytes: projectsBytes,
            tempBuildBytes: tempBytes,
            availableDeviceBytes: freeBytes,
            projectCount: projectFolders
        )
    }

    /// Cleans ONLY temporary build caches; never deletes user project files.
    public func cleanTemporaryBuildCache() throws -> Int64 {
        let fm = FileManager.default
        let freed = Self.directorySize(at: tempBuildDirectory)
        if fm.fileExists(atPath: tempBuildDirectory.path) {
            let items = try fm.contentsOfDirectory(at: tempBuildDirectory, includingPropertiesForKeys: nil)
            for item in items {
                try fm.removeItem(at: item)
            }
        }
        refreshSummary()
        return freed
    }

    public func makeTempWorkspaceURL(prefix: String = "build") throws -> URL {
        let dir = tempBuildDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public func createBookmark(for url: URL) -> Data? {
        try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    @discardableResult
    public func beginSecurityScopedAccess(url: URL) -> Bool {
        if url.startAccessingSecurityScopedResource() {
            if !activeScopedURLs.contains(url) {
                activeScopedURLs.append(url)
            }
            return true
        }
        return false
    }

    public func endAllSecurityScopedAccess() {
        for url in activeScopedURLs {
            url.stopAccessingSecurityScopedResource()
        }
        activeScopedURLs.removeAll()
    }

    public func resolveBookmark(_ data: Data) -> URL? {
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            return nil
        }
        _ = beginSecurityScopedAccess(url: url)
        return url
    }

    public nonisolated static func directorySize(at url: URL) -> Int64 {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsPackageDescendants],
            errorHandler: nil
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else { continue }
            total += Int64(size)
        }
        return total
    }

    public nonisolated static func availableDiskSpace(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    public nonisolated static func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
