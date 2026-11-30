import Foundation

@MainActor
public final class CompilerRegistry: ObservableObject {
    public static let shared = CompilerRegistry()

    public let cModule = CCompilerModule()
    public let cppModule = CppCompilerModule()
    public let wasmModule = WasmCompilerModule()
    public let jsModule = JavaScriptEngineModule()
    public let pythonModule = PythonRuntimeModule()
    public let swiftAnalyzer = SwiftAnalyzerModule()

    public let diagnosticsEngineInfo = CompilerModuleInfo(
        id: "zxcode.diagnostics",
        name: "ZXCode Compiler Diagnostics Engine",
        version: "1.0",
        languages: SourceLanguage.allCases,
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "MIT (ZXCode)",
        memoryFootprint: "< 2 MB",
        executionMode: "Unified Diagnostic Aggregator",
        limitationsNote: "Normalizes file:line:column errors and warnings from all compiler modules into Issue Navigator and Editor squiggles.",
        capabilities: [.diagnostics]
    )

    @Published public private(set) var selfTestResults: [String: (passed: Bool, summary: String)] = [:]

    public var allModules: [any CompilerModule] {
        [cModule, cppModule, wasmModule, jsModule, pythonModule, swiftAnalyzer]
    }

    public var allInfos: [CompilerModuleInfo] {
        allModules.map(\.info) + [diagnosticsEngineInfo]
    }

    public init() {}

    public func module(for projectKind: ProjectKind) -> any CompilerModule {
        switch projectKind {
        case .cConsole: return cModule
        case .cppConsole: return cppModule
        case .webAssembly: return wasmModule
        case .javascript, .typescript: return jsModule
        case .python: return pythonModule
        case .iosSwiftUI, .iosUIKit, .xcodeProject, .blank: return swiftAnalyzer
        }
    }

    public func module(for language: SourceLanguage) -> (any CompilerModule)? {
        switch language {
        case .c: return cModule
        case .cpp: return cppModule
        case .wat: return wasmModule
        case .javascript, .typescript: return jsModule
        case .python: return pythonModule
        case .swift, .objectiveC: return swiftAnalyzer
        default: return nil
        }
    }

    public func runAllSelfTests() async {
        var results: [String: (Bool, String)] = [:]
        for mod in allModules {
            let res = await mod.runSelfTest()
            results[mod.info.id] = res
        }
        selfTestResults = results
    }
}
