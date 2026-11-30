import Foundation

// MARK: - Project & Files

public enum ProjectKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case iosSwiftUI = "iOS SwiftUI App"
    case iosUIKit = "iOS UIKit App"
    case cConsole = "C (WASI WebAssembly)"
    case cppConsole = "C++ Console"
    case webAssembly = "WebAssembly (WAT)"
    case javascript = "JavaScript"
    case typescript = "TypeScript"
    case python = "Python 3"
    case xcodeProject = "Xcode Project"
    case blank = "Blank Project"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .iosSwiftUI: return "swift"
        case .iosUIKit: return "iphone"
        case .cConsole: return "c.square"
        case .cppConsole: return "plus.square"
        case .webAssembly: return "cpu"
        case .javascript: return "curlybraces"
        case .typescript: return "t.square"
        case .python: return "chevron.left.forwardslash.chevron.right"
        case .xcodeProject: return "hammer"
        case .blank: return "folder"
        }
    }

    public var subtitle: String {
        switch self {
        case .iosSwiftUI: return "SwiftUI iOS project template with Info.plist, Assets & .xcodeproj"
        case .iosUIKit: return "UIKit AppDelegate/SceneDelegate template with .xcodeproj"
        case .cConsole: return "Compiles C99 locally to WASI .wasm and executes on WasmKit"
        case .cppConsole: return "C++ subset frontend & local runtime with std::cout and classes"
        case .webAssembly: return "Assembles WebAssembly Text (.wat) to .wasm and runs via WASI"
        case .javascript: return "Runs locally via Apple JavaScriptCore with console capture"
        case .typescript: return "Transpiles TypeScript locally and executes in JavaScriptCore"
        case .python: return "Pure-Swift Python 3 runtime with breakpoints and variable inspection"
        case .xcodeProject: return "Imported .xcodeproj / .xcworkspace project"
        case .blank: return "Empty multi-language workspace"
        }
    }

    public var supportsLocalExecution: Bool {
        switch self {
        case .cConsole, .cppConsole, .webAssembly, .javascript, .typescript, .python:
            return true
        case .iosSwiftUI, .iosUIKit, .xcodeProject, .blank:
            return false
        }
    }
}

public struct ZXProjectConfig: Codable, Equatable, Sendable {
    public var name: String
    public var kind: ProjectKind
    public var bundleIdentifier: String
    public var organizationName: String
    public var deploymentTarget: String
    public var entryFile: String
    public var defaultConfiguration: BuildConfiguration

    public init(
        name: String,
        kind: ProjectKind,
        bundleIdentifier: String = "com.example.app",
        organizationName: String = "Developer",
        deploymentTarget: String = "18.0",
        entryFile: String = "",
        defaultConfiguration: BuildConfiguration = .debug
    ) {
        self.name = name
        self.kind = kind
        self.bundleIdentifier = bundleIdentifier
        self.organizationName = organizationName
        self.deploymentTarget = deploymentTarget
        self.entryFile = entryFile
        self.defaultConfiguration = defaultConfiguration
    }
}

public struct ZXProject: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var rootPath: String
    public var kind: ProjectKind
    public var lastOpenedAt: Date
    public var securityBookmarkData: Data?

    public var rootURL: URL {
        URL(fileURLWithPath: rootPath, isDirectory: true)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        rootURL: URL,
        kind: ProjectKind,
        lastOpenedAt: Date = Date(),
        securityBookmarkData: Data? = nil
    ) {
        self.id = id
        self.name = name
        self.rootPath = rootURL.path
        self.kind = kind
        self.lastOpenedAt = lastOpenedAt
        self.securityBookmarkData = securityBookmarkData
    }
}

public final class FileNode: Identifiable, Hashable, @unchecked Sendable {
    public let id: String
    public let url: URL
    public var name: String
    public let isDirectory: Bool
    public var children: [FileNode]?
    public var isLoaded: Bool

    public init(url: URL, isDirectory: Bool, children: [FileNode]? = nil, isLoaded: Bool = false) {
        self.id = url.standardizedFileURL.path
        self.url = url
        self.name = url.lastPathComponent
        self.isDirectory = isDirectory
        self.children = children
        self.isLoaded = isLoaded
    }

    public static func == (lhs: FileNode, rhs: FileNode) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.isDirectory == rhs.isDirectory
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Editor & Language

public struct EditorTab: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var fileURL: URL
    public var title: String
    public var language: SourceLanguage
    public var content: String
    public var isDirty: Bool
    public var cursorLine: Int
    public var cursorColumn: Int
    public var scrollOffsetY: Double

    public init(
        id: UUID = UUID(),
        fileURL: URL,
        language: SourceLanguage,
        content: String,
        isDirty: Bool = false,
        cursorLine: Int = 1,
        cursorColumn: Int = 1,
        scrollOffsetY: Double = 0
    ) {
        self.id = id
        self.fileURL = fileURL
        self.title = fileURL.lastPathComponent
        self.language = language
        self.content = content
        self.isDirty = isDirty
        self.cursorLine = cursorLine
        self.cursorColumn = cursorColumn
        self.scrollOffsetY = scrollOffsetY
    }
}

public enum DiagnosticSeverity: String, Codable, Comparable, Sendable {
    case note
    case warning
    case error

    private var rank: Int {
        switch self {
        case .note: return 0
        case .warning: return 1
        case .error: return 2
        }
    }

    public static func < (lhs: DiagnosticSeverity, rhs: DiagnosticSeverity) -> Bool {
        lhs.rank < rhs.rank
    }
}

public struct Diagnostic: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: UUID
    public let severity: DiagnosticSeverity
    public let message: String
    public let fileURL: URL?
    public let line: Int
    public let column: Int
    public let source: String

    public init(
        id: UUID = UUID(),
        severity: DiagnosticSeverity,
        message: String,
        fileURL: URL? = nil,
        line: Int = 1,
        column: Int = 1,
        source: String = "Compiler"
    ) {
        self.id = id
        self.severity = severity
        self.message = message
        self.fileURL = fileURL
        self.line = max(1, line)
        self.column = max(1, column)
        self.source = source
    }
}

public enum SymbolKind: String, Codable, Sendable {
    case `class` = "Class"
    case `struct` = "Struct"
    case `enum` = "Enum"
    case `protocol` = "Protocol"
    case actor = "Actor"
    case `extension` = "Extension"
    case function = "Function"
    case property = "Property"
    case macro = "Macro"
    case view = "SwiftUI View"

    public var iconName: String {
        switch self {
        case .class: return "c.square.fill"
        case .struct: return "s.square.fill"
        case .enum: return "e.square.fill"
        case .protocol: return "p.square.fill"
        case .actor: return "a.square.fill"
        case .extension: return "puzzlepiece.extension.fill"
        case .function: return "f.cursive.circle.fill"
        case .property: return "v.square.fill"
        case .macro: return "number.square.fill"
        case .view: return "swift"
        }
    }
}

public struct CodeSymbol: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let name: String
    public let kind: SymbolKind
    public let line: Int
    public let detail: String
    public let fileURL: URL?

    public init(
        id: UUID = UUID(),
        name: String,
        kind: SymbolKind,
        line: Int,
        detail: String = "",
        fileURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.line = line
        self.detail = detail
        self.fileURL = fileURL
    }
}

public struct FoldRegion: Identifiable, Hashable, Sendable {
    public let id: String
    public let startLine: Int
    public let endLine: Int
    public let label: String

    public init(startLine: Int, endLine: Int, label: String = "{...}") {
        self.id = "\(startLine)-\(endLine)"
        self.startLine = startLine
        self.endLine = endLine
        self.label = label
    }
}

public struct Breakpoint: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let filePath: String
    public let line: Int
    public var isEnabled: Bool
    public var condition: String?

    public var fileName: String {
        URL(fileURLWithPath: filePath).lastPathComponent
    }

    public init(
        id: UUID = UUID(),
        filePath: String,
        line: Int,
        isEnabled: Bool = true,
        condition: String? = nil
    ) {
        self.id = id
        self.filePath = filePath
        self.line = line
        self.isEnabled = isEnabled
        self.condition = condition
    }
}

// MARK: - Build & UI Navigation Enums

public enum BuildConfiguration: String, Codable, CaseIterable, Identifiable, Sendable {
    case debug = "Debug"
    case release = "Release"

    public var id: String { rawValue }
}

public enum NavigatorTab: String, CaseIterable, Identifiable, Sendable {
    case project = "Project"
    case search = "Search"
    case symbols = "Symbols"
    case issues = "Issues"
    case tests = "Tests"
    case assets = "Assets"
    case git = "Source Control"
    case products = "Products"
    case compilers = "Compilers"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .project: return "folder"
        case .search: return "magnifyingglass"
        case .symbols: return "square.grid.2x2"
        case .issues: return "exclamationmark.triangle"
        case .tests: return "diamond"
        case .assets: return "photo.on.rectangle"
        case .git: return "arrow.triangle.branch"
        case .products: return "shippingbox"
        case .compilers: return "cpu"
        }
    }
}

public enum InspectorTab: String, CaseIterable, Identifiable, Sendable {
    case fileInfo = "File"
    case projectSettings = "Project"
    case buildSettings = "Build"
    case assetProperties = "Assets"
    case quickHelp = "Help"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .fileInfo: return "doc.text"
        case .projectSettings: return "gearshape.2"
        case .buildSettings: return "wrench.and.screwdriver"
        case .assetProperties: return "photo"
        case .quickHelp: return "questionmark.circle"
        }
    }
}

public enum BottomPanelTab: String, CaseIterable, Identifiable, Sendable {
    case buildOutput = "Build Output"
    case errors = "Issues"
    case debugConsole = "Debug Console"
    case terminal = "Local Shell"

    public var id: String { rawValue }

    public var iconName: String {
        switch self {
        case .buildOutput: return "hammer"
        case .errors: return "xmark.octagon"
        case .debugConsole: return "ladybug"
        case .terminal: return "terminal"
        }
    }
}

public enum AppThemeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case dark = "Dark"
    case light = "Light"

    public var id: String { rawValue }
}
