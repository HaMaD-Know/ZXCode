import Foundation

public enum AssetKind: String, CaseIterable, Identifiable, Sendable {
    case image = "Image"
    case svg = "Vector SVG"
    case pdf = "PDF Document"
    case font = "Font"
    case audio = "Audio"
    case video = "Video"
    case data = "JSON / XML"
    case catalog = "Asset Catalog"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .image: return "photo"
        case .svg: return "beziercurve"
        case .pdf: return "doc.richtext"
        case .font: return "textformat"
        case .audio: return "waveform"
        case .video: return "film"
        case .data: return "curlybraces"
        case .catalog: return "folder.badge.gearshape"
        }
    }
}

public struct ProjectAssetItem: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { url.standardizedFileURL.path }
    public let url: URL
    public let name: String
    public let relativePath: String
    public let kind: AssetKind
    public let fileSizeBytes: Int64
    public var pixelDimensions: String?
    public var detailSummary: String

    public init(
        url: URL,
        relativePath: String,
        kind: AssetKind,
        fileSizeBytes: Int64,
        pixelDimensions: String? = nil,
        detailSummary: String = ""
    ) {
        self.url = url
        self.name = url.lastPathComponent
        self.relativePath = relativePath
        self.kind = kind
        self.fileSizeBytes = fileSizeBytes
        self.pixelDimensions = pixelDimensions
        self.detailSummary = detailSummary
    }
}
