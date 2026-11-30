import Foundation
import UIKit
import PDFKit
import AVFoundation
import ImageIO

@MainActor
public final class AssetManagerEngine: ObservableObject {
    @Published public private(set) var assets: [ProjectAssetItem] = []
    @Published public private(set) var catalogFolders: [URL] = []

    public init() {}

    public func scanAssets(in projectRoot: URL?, indexedFiles: [URL]) {
        guard let projectRoot else {
            assets = []
            catalogFolders = []
            return
        }

        var catalogs: Set<URL> = []
        var items: [ProjectAssetItem] = []

        for url in indexedFiles {
            let path = url.path
            if let xcRange = path.range(of: ".xcassets") {
                let catPath = String(path[..<xcRange.upperBound])
                catalogs.insert(URL(fileURLWithPath: catPath, isDirectory: true))
            }

            let ext = url.pathExtension.lowercased()
            let kind: AssetKind?
            switch ext {
            case "png", "jpg", "jpeg": kind = .image
            case "svg": kind = .svg
            case "pdf": kind = .pdf
            case "ttf", "otf": kind = .font
            case "mp3", "wav", "m4a", "aac": kind = .audio
            case "mp4", "mov": kind = .video
            case "json", "xml":
                if url.lastPathComponent == "Contents.json" { kind = nil }
                else { kind = .data }
            default: kind = nil
            }

            guard let kind else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
            let rel = url.path.replacingOccurrences(of: projectRoot.path + "/", with: "")
            var dims: String?
            var detail = StorageManager.formattedBytes(size)

            if kind == .image, let src = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
               let w = props[kCGImagePropertyPixelWidth] as? Int,
               let h = props[kCGImagePropertyPixelHeight] as? Int {
                dims = "\(w) × \(h) px"
                detail = "\(w) × \(h) px · \(detail)"
            } else if kind == .pdf, let doc = PDFDocument(url: url) {
                detail = "\(doc.pageCount) page(s) · \(detail)"
            }

            items.append(ProjectAssetItem(
                url: url,
                relativePath: rel,
                kind: kind,
                fileSizeBytes: size,
                pixelDimensions: dims,
                detailSummary: detail
            ))
        }

        assets = items.sorted { $0.relativePath < $1.relativePath }
        catalogFolders = catalogs.sorted { $0.path < $1.path }
    }

    public func importAsset(from sourceURL: URL, into destinationFolder: URL, projectManager: ProjectManager) throws -> URL {
        let scoped = StorageManager.shared.beginSecurityScopedAccess(url: sourceURL)
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        try FileManager.default.createDirectory(at: destinationFolder, withIntermediateDirectories: true)
        let dest = destinationFolder.appendingPathComponent(sourceURL.lastPathComponent)
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: sourceURL, to: dest)
        projectManager.reloadProjectTree()
        return dest
    }

    public func updateAppIcon(from imageURL: URL, in catalogURL: URL, projectManager: ProjectManager) throws {
        let scoped = StorageManager.shared.beginSecurityScopedAccess(url: imageURL)
        defer { if scoped { imageURL.stopAccessingSecurityScopedResource() } }

        let iconSet = catalogURL.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
        let dest = iconSet.appendingPathComponent("AppIcon-1024.png")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: imageURL, to: dest)

        let contents = """
        {
          "images" : [
            {
              "filename" : "AppIcon-1024.png",
              "idiom" : "universal",
              "platform" : "ios",
              "size" : "1024x1024"
            }
          ],
          "info" : {
            "author" : "xcode",
            "version" : 1
          }
        }
        """
        try contents.write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
        projectManager.reloadProjectTree()
    }
}
