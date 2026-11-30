import Foundation

public final class SwiftAnalyzerModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.swift.analyzer",
        name: "Swift & Objective-C Structural Analyzer",
        version: "ZXCode 1.0",
        languages: [.swift, .objectiveC],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "MIT (ZXCode)",
        memoryFootprint: "< 5 MB",
        executionMode: "Static Lexical, Delimiter & iOS SDK Boundary Analyzer",
        limitationsNote: "Validates syntax, delimiters, symbols, and SwiftUI/UIKit structure locally. Native ARM64 Mach-O compilation/linking against Apple's proprietary iOS SDK requires macOS Xcode (swiftc + iPhoneOS.sdk cannot legally be redistributed in an iPad app).",
        capabilities: [.syntaxCheck, .diagnostics]
    )

    private let appleSDKModules: Set<String> = [
        "SwiftUI", "UIKit", "Foundation", "Combine", "CoreData", "SwiftData",
        "AVFoundation", "MapKit", "CoreGraphics", "CoreLocation", "Metal", "MetalKit",
        "WebKit", "PDFKit", "CloudKit", "StoreKit", "UserNotifications", "WidgetKit"
    ]

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        var diagnostics: [Diagnostic] = []
        var logs: [String] = []
        var importedAppleFrameworks: Set<String> = []

        let swiftFiles = request.sourceFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "swift" || ext == "m" || ext == "mm" || ext == "h"
        }

        guard !swiftFiles.isEmpty else {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No Swift or Objective-C source files found in project.", source: info.name)],
                logs: ["No Swift/Objective-C sources found."],
                durationMs: elapsedMs(since: start)
            )
        }

        for file in swiftFiles {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else {
                diagnostics.append(Diagnostic(severity: .error, message: "Unable to read \(file.lastPathComponent).", fileURL: file, source: info.name))
                continue
            }

            let lang = SourceLanguage.detect(for: file, content: source)
            let fileDiags = analyzeFile(source: source, language: lang, fileURL: file, foundSDKImports: &importedAppleFrameworks)
            diagnostics.append(contentsOf: fileDiags)
            logs.append("Analyzed \(file.lastPathComponent): \(fileDiags.filter { $0.severity == .error }.count) error(s)")
        }

        if !importedAppleFrameworks.isEmpty {
            let list = importedAppleFrameworks.sorted().joined(separator: ", ")
            let note = "iOS SDK Linking Boundary: Local syntax and structural checks passed, but linking against Apple proprietary frameworks (\(list)) requires macOS Xcode / iPhoneOS.sdk (which cannot be bundled on iPadOS). Use ZXCode IPA Builder if you have a precompiled .app bundle."
            diagnostics.append(Diagnostic(severity: .warning, message: note, fileURL: swiftFiles.first, line: 1, column: 1, source: "iOS SDK Check"))
            logs.append("[NOTICE] \(note)")
        }

        let hasErrors = diagnostics.contains { $0.severity == .error }
        return CompilationOutput(
            success: !hasErrors,
            diagnostics: diagnostics,
            artifactURLs: [],
            logs: logs,
            durationMs: elapsedMs(since: start)
        )
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        let compileResult = await compile(CompilationRequest(
            projectRoot: request.projectRoot,
            sourceFiles: [request.entryFile],
            outputDirectory: request.projectRoot.appendingPathComponent(".zxcode/build"),
            configuration: .debug,
            entryFile: request.entryFile
        ))

        let errLines = compileResult.diagnostics.map { "[\($0.severity.rawValue.uppercased())] Line \($0.line): \($0.message)" }
        return ExecutionOutput(
            exitCode: compileResult.success ? 0 : 1,
            stdout: compileResult.success ? "Swift/Obj-C structural analysis passed. Native iOS binary execution requires a compiled .app built with Apple's iOS SDK." : "",
            stderr: errLines.joined(separator: "\n"),
            diagnostics: compileResult.diagnostics,
            durationMs: compileResult.durationMs
        )
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        var found: Set<String> = []
        let validDiags = analyzeFile(
            source: "import SwiftUI\nstruct DemoView: View { var body: some View { Text(\"Hi\") } }\n",
            language: .swift,
            fileURL: URL(fileURLWithPath: "/tmp/DemoView.swift"),
            foundSDKImports: &found
        )
        let brokenDiags = analyzeFile(
            source: "func bad() {\n  let x = (1 + 2\n",
            language: .swift,
            fileURL: URL(fileURLWithPath: "/tmp/Broken.swift"),
            foundSDKImports: &found
        )
        let ok = validDiags.isEmpty && found.contains("SwiftUI") && brokenDiags.contains { $0.severity == .error }
        return (ok, ok ? "Swift structural analyzer verified (syntax + Apple SDK detection)." : "Swift analyzer self-test failed.")
    }

    public func analyzeFile(
        source: String,
        language: SourceLanguage,
        fileURL: URL,
        foundSDKImports: inout Set<String>
    ) -> [Diagnostic] {
        var diagnostics: [Diagnostic] = []
        let lines = source.components(separatedBy: .newlines)

        var stack: [(char: Character, line: Int, col: Int)] = []
        var inBlockComment = false

        for (lineIdx, line) in lines.enumerated() {
            let lineNum = lineIdx + 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if language == .swift && trimmed.hasPrefix("import ") {
                let mod = trimmed.dropFirst("import ".count).trimmingCharacters(in: .whitespaces)
                if appleSDKModules.contains(mod) {
                    foundSDKImports.insert(mod)
                }
            } else if language == .objectiveC && (trimmed.hasPrefix("#import <") || trimmed.hasPrefix("@import ")) {
                if trimmed.contains("UIKit") { foundSDKImports.insert("UIKit") }
                if trimmed.contains("Foundation") { foundSDKImports.insert("Foundation") }
            }

            let chars = Array(line)
            var i = 0
            var inString = false
            var stringChar: Character = "\""

            while i < chars.count {
                let c = chars[i]
                let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil

                if inBlockComment {
                    if c == "*" && next == "/" {
                        inBlockComment = false
                        i += 2
                        continue
                    }
                    i += 1
                    continue
                }

                if inString {
                    if c == "\\" {
                        i += 2
                        continue
                    }
                    if c == stringChar {
                        inString = false
                    }
                    i += 1
                    continue
                }

                if c == "/" && next == "/" {
                    break
                }
                if c == "/" && next == "*" {
                    inBlockComment = true
                    i += 2
                    continue
                }

                if c == "\"" || c == "'" {
                    inString = true
                    stringChar = c
                    i += 1
                    continue
                }

                if c == "(" || c == "[" || c == "{" {
                    stack.append((c, lineNum, i + 1))
                } else if c == ")" || c == "]" || c == "}" {
                    let expected: Character = c == ")" ? "(" : (c == "]" ? "[" : "{")
                    if let last = stack.last, last.char == expected {
                        stack.removeLast()
                    } else {
                        diagnostics.append(Diagnostic(
                            severity: .error,
                            message: "Unexpected closing delimiter '\(c)'.",
                            fileURL: fileURL,
                            line: lineNum,
                            column: i + 1,
                            source: "SwiftAnalyzer"
                        ))
                    }
                }
                i += 1
            }

            if inString {
                diagnostics.append(Diagnostic(
                    severity: .error,
                    message: "Unterminated string literal.",
                    fileURL: fileURL,
                    line: lineNum,
                    column: max(1, chars.count),
                    source: "SwiftAnalyzer"
                ))
            }
        }

        if inBlockComment {
            diagnostics.append(Diagnostic(
                severity: .error,
                message: "Unterminated block comment '/*'.",
                fileURL: fileURL,
                line: lines.count,
                column: 1,
                source: "SwiftAnalyzer"
            ))
        }

        for unclosed in stack {
            diagnostics.append(Diagnostic(
                severity: .error,
                message: "Unclosed '\(unclosed.char)' opened at line \(unclosed.line).",
                fileURL: fileURL,
                line: unclosed.line,
                column: unclosed.col,
                source: "SwiftAnalyzer"
            ))
        }

        if language == .swift, source.contains(": View"), !source.contains("var body:") {
            diagnostics.append(Diagnostic(
                severity: .warning,
                message: "SwiftUI View declaration appears to be missing 'var body: some View'.",
                fileURL: fileURL,
                line: 1,
                column: 1,
                source: "SwiftAnalyzer"
            ))
        }

        return diagnostics
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}
