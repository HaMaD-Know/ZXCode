import Foundation

public enum CompilerCapability: String, Codable, CaseIterable, Sendable {
    case compile = "Compile"
    case execute = "Execute"
    case syntaxCheck = "Syntax Check"
    case diagnostics = "Diagnostics"
    case debuggable = "Breakpoints & Variables"
}

public struct CompilerModuleInfo: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let version: String
    public let languages: [SourceLanguage]
    public let arm64Supported: Bool
    public let iPadOSCompatible: Bool
    public let jitFree: Bool
    public let license: String
    public let memoryFootprint: String
    public let executionMode: String
    public let limitationsNote: String
    public let capabilities: [CompilerCapability]

    public init(
        id: String,
        name: String,
        version: String,
        languages: [SourceLanguage],
        arm64Supported: Bool = true,
        iPadOSCompatible: Bool = true,
        jitFree: Bool = true,
        license: String,
        memoryFootprint: String,
        executionMode: String,
        limitationsNote: String,
        capabilities: [CompilerCapability]
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.languages = languages
        self.arm64Supported = arm64Supported
        self.iPadOSCompatible = iPadOSCompatible
        self.jitFree = jitFree
        self.license = license
        self.memoryFootprint = memoryFootprint
        self.executionMode = executionMode
        self.limitationsNote = limitationsNote
        self.capabilities = capabilities
    }
}

public struct CompilationRequest: Sendable {
    public let projectRoot: URL
    public let sourceFiles: [URL]
    public let outputDirectory: URL
    public let configuration: BuildConfiguration
    public let entryFile: URL?

    public init(
        projectRoot: URL,
        sourceFiles: [URL],
        outputDirectory: URL,
        configuration: BuildConfiguration,
        entryFile: URL? = nil
    ) {
        self.projectRoot = projectRoot
        self.sourceFiles = sourceFiles
        self.outputDirectory = outputDirectory
        self.configuration = configuration
        self.entryFile = entryFile
    }
}

public struct CompilationOutput: Sendable {
    public let success: Bool
    public let diagnostics: [Diagnostic]
    public let artifactURLs: [URL]
    public let logs: [String]
    public let durationMs: Int

    public init(
        success: Bool,
        diagnostics: [Diagnostic],
        artifactURLs: [URL] = [],
        logs: [String] = [],
        durationMs: Int = 0
    ) {
        self.success = success
        self.diagnostics = diagnostics
        self.artifactURLs = artifactURLs
        self.logs = logs
        self.durationMs = durationMs
    }
}

public struct ExecutionRequest: Sendable {
    public let projectRoot: URL
    public let entryFile: URL
    public let artifactURLs: [URL]
    public let arguments: [String]

    public init(
        projectRoot: URL,
        entryFile: URL,
        artifactURLs: [URL] = [],
        arguments: [String] = []
    ) {
        self.projectRoot = projectRoot
        self.entryFile = entryFile
        self.artifactURLs = artifactURLs
        self.arguments = arguments
    }
}

public struct ExecutionOutput: Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
    public let diagnostics: [Diagnostic]
    public let stackTrace: [String]
    public let durationMs: Int

    public var succeeded: Bool { exitCode == 0 }

    public init(
        exitCode: Int32,
        stdout: String,
        stderr: String,
        diagnostics: [Diagnostic] = [],
        stackTrace: [String] = [],
        durationMs: Int = 0
    ) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
        self.diagnostics = diagnostics
        self.stackTrace = stackTrace
        self.durationMs = durationMs
    }
}

public protocol CompilerModule: Sendable {
    var info: CompilerModuleInfo { get }
    func compile(_ request: CompilationRequest) async -> CompilationOutput
    func run(_ request: ExecutionRequest) async -> ExecutionOutput
    func runSelfTest() async -> (passed: Bool, summary: String)
}
