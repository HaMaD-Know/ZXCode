import Foundation
import ZIPFoundation

public struct ZipEntryInfo: Identifiable, Equatable, Sendable {
    public var id: String { path }
    public let path: String
    public let isDirectory: Bool
    public let uncompressedSize: UInt64
    public let compressedSize: UInt64
    public let crc32: UInt32
}

public enum SafeZipError: LocalizedError, Equatable {
    case unreadableArchive(String)
    case uncreatableArchive(String)
    case pathTraversalDetected(String)
    case symlinkEscapeDetected(String)
    case entryLimitExceeded(Int)
    case extractionFailed(String)
    case sourceMissing(String)

    public var errorDescription: String? {
        switch self {
        case .unreadableArchive(let path):
            return "Unable to open archive at \(path)."
        case .uncreatableArchive(let path):
            return "Unable to create archive at \(path)."
        case .pathTraversalDetected(let entry):
            return "Blocked unsafe archive entry (path traversal): \(entry)"
        case .symlinkEscapeDetected(let entry):
            return "Blocked symbolic link in archive: \(entry)"
        case .entryLimitExceeded(let maxCount):
            return "Archive exceeds maximum permitted entry limit (\(maxCount))."
        case .extractionFailed(let reason):
            return "Archive extraction failed: \(reason)"
        case .sourceMissing(let path):
            return "Source path does not exist: \(path)"
        }
    }
}

public enum SafeZipArchive {
    public static let maxEntries = 50_000

    public static func validateEntryPath(_ entryPath: String, inside destinationRoot: URL) throws -> URL {
        if entryPath.hasPrefix("/") || entryPath.hasPrefix("\\") {
            throw SafeZipError.pathTraversalDetected(entryPath)
        }
        let normalizedComponents = entryPath
            .replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)

        if normalizedComponents.contains("..") {
            throw SafeZipError.pathTraversalDetected(entryPath)
        }

        let canonicalRoot = destinationRoot.resolvingSymlinksInPath().standardizedFileURL
        var target = canonicalRoot
        for component in normalizedComponents {
            target.appendPathComponent(component, isDirectory: false)
        }
        let standardizedTarget = target.standardizedFileURL
        let rootPrefix = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
        guard standardizedTarget.path == canonicalRoot.path || standardizedTarget.path.hasPrefix(rootPrefix) else {
            throw SafeZipError.pathTraversalDetected(entryPath)
        }
        return standardizedTarget
    }

    public static func listEntries(at archiveURL: URL) throws -> [ZipEntryInfo] {
        let archive: Archive
        do {
            archive = try Archive(url: archiveURL, accessMode: .read)
        } catch {
            throw SafeZipError.unreadableArchive(archiveURL.path)
        }

        var items: [ZipEntryInfo] = []
        for entry in archive {
            items.append(
                ZipEntryInfo(
                    path: entry.path,
                    isDirectory: entry.type == .directory,
                    uncompressedSize: entry.uncompressedSize,
                    compressedSize: entry.compressedSize,
                    crc32: entry.checksum
                )
            )
        }
        return items
    }

    public static func extract(
        zipURL: URL,
        to destinationURL: URL,
        progress: Progress? = nil
    ) throws -> [URL] {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationURL, withIntermediateDirectories: true)

        let archive: Archive
        do {
            archive = try Archive(url: zipURL, accessMode: .read)
        } catch {
            throw SafeZipError.unreadableArchive(zipURL.path)
        }

        var extractedURLs: [URL] = []
        var count = 0

        for entry in archive {
            count += 1
            if count > maxEntries {
                throw SafeZipError.entryLimitExceeded(maxEntries)
            }

            if entry.type == .symlink {
                throw SafeZipError.symlinkEscapeDetected(entry.path)
            }

            let targetURL = try validateEntryPath(entry.path, inside: destinationURL)

            if entry.type == .directory {
                try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
            } else {
                let parent = targetURL.deletingLastPathComponent()
                try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
                if fileManager.fileExists(atPath: targetURL.path) {
                    try fileManager.removeItem(at: targetURL)
                }
                do {
                    _ = try archive.extract(entry, to: targetURL, skipCRC32: false, progress: progress)
                } catch {
                    throw SafeZipError.extractionFailed("\(entry.path): \(error.localizedDescription)")
                }
                extractedURLs.append(targetURL)
            }
        }
        return extractedURLs
    }

    public static func createArchive(
        from sourceURL: URL,
        to destinationURL: URL,
        shouldKeepParent: Bool = true,
        progress: Progress? = nil
    ) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: sourceURL.path) else {
            throw SafeZipError.sourceMissing(sourceURL.path)
        }

        let parentDir = destinationURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true)

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }

        do {
            try fileManager.zipItem(
                at: sourceURL,
                to: destinationURL,
                shouldKeepParent: shouldKeepParent,
                compressionMethod: .deflate,
                progress: progress
            )
        } catch {
            throw SafeZipError.uncreatableArchive("\(destinationURL.path): \(error.localizedDescription)")
        }
    }
}
