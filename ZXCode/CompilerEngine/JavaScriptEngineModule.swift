import Foundation
import JavaScriptCore

public final class JavaScriptEngineModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.js",
        name: "JavaScriptCore & TypeScript",
        version: "System JSC + TS 5.x Stripper",
        languages: [.javascript, .typescript],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "Apple System Framework (JavaScriptCore)",
        memoryFootprint: "~12 MB per JSContext",
        executionMode: "In-Process Apple JavaScriptCore VM",
        limitationsNote: "Runs ECMAScript locally via JavaScriptCore with TypeScript type-stripping. Node.js native C++ addons and npm binary packages are unsupported.",
        capabilities: [.syntaxCheck, .compile, .execute, .diagnostics]
    )

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        let fm = FileManager.default
        try? fm.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)

        var diagnostics: [Diagnostic] = []
        var artifacts: [URL] = []
        var logs: [String] = []

        let jsFiles = request.sourceFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "js" || ext == "mjs" || ext == "ts"
        }

        guard !jsFiles.isEmpty else {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No JavaScript or TypeScript source files found.", source: info.name)],
                logs: ["No .js or .ts files found."],
                durationMs: elapsedMs(since: start)
            )
        }

        for file in jsFiles {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else {
                diagnostics.append(Diagnostic(severity: .error, message: "Unable to read \(file.lastPathComponent).", fileURL: file, source: info.name))
                continue
            }

            let isTS = file.pathExtension.lowercased() == "ts"
            let compiledJS: String
            if isTS {
                let tsResult = TypeScriptTranspiler.transpile(source, fileURL: file)
                diagnostics.append(contentsOf: tsResult.diagnostics)
                compiledJS = tsResult.javascript
                let outURL = request.outputDirectory.appendingPathComponent(file.deletingPathExtension().lastPathComponent + ".js")
                try? compiledJS.write(to: outURL, atomically: true, encoding: .utf8)
                artifacts.append(outURL)
                logs.append("Transpiled TypeScript \(file.lastPathComponent) -> \(outURL.lastPathComponent)")
            } else {
                compiledJS = source
                let outURL = request.outputDirectory.appendingPathComponent(file.lastPathComponent)
                try? compiledJS.write(to: outURL, atomically: true, encoding: .utf8)
                artifacts.append(outURL)
            }

            // Syntax check via JSContext parse-only wrap
            if let syntaxDiag = validateJSSyntax(compiledJS, fileURL: file) {
                diagnostics.append(syntaxDiag)
            } else {
                logs.append("Validated JS syntax: \(file.lastPathComponent)")
            }
        }

        let hasErrors = diagnostics.contains { $0.severity == .error }
        return CompilationOutput(
            success: !hasErrors,
            diagnostics: diagnostics,
            artifactURLs: artifacts,
            logs: logs,
            durationMs: elapsedMs(since: start)
        )
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        let start = Date()
        guard let source = try? String(contentsOf: request.entryFile, encoding: .utf8) else {
            return ExecutionOutput(
                exitCode: 1,
                stdout: "",
                stderr: "Unable to read \(request.entryFile.path)",
                durationMs: elapsedMs(since: start)
            )
        }

        let isTS = request.entryFile.pathExtension.lowercased() == "ts"
        let jsSource: String
        var diagnostics: [Diagnostic] = []
        if isTS {
            let res = TypeScriptTranspiler.transpile(source, fileURL: request.entryFile)
            diagnostics.append(contentsOf: res.diagnostics)
            jsSource = res.javascript
        } else {
            jsSource = source
        }

        if let syntaxError = validateJSSyntax(jsSource, fileURL: request.entryFile) {
            diagnostics.append(syntaxError)
            return ExecutionOutput(
                exitCode: 1,
                stdout: "",
                stderr: syntaxError.message,
                diagnostics: diagnostics,
                durationMs: elapsedMs(since: start)
            )
        }

        guard let context = JSContext() else {
            return ExecutionOutput(exitCode: 1, stdout: "", stderr: "Failed to initialize JSContext.", durationMs: elapsedMs(since: start))
        }

        var stdoutLines: [String] = []
        var stderrLines: [String] = []
        var stackTrace: [String] = []

        context.exceptionHandler = { _, exception in
            let msg = exception?.toString() ?? "Unknown JS Error"
            let line = exception?.objectForKeyedSubscript("line")?.toInt32() ?? 1
            let col = exception?.objectForKeyedSubscript("column")?.toInt32() ?? 1
            let stack = exception?.objectForKeyedSubscript("stack")?.toString() ?? ""
            stderrLines.append("Line \(line):\(col): \(msg)")
            if !stack.isEmpty {
                stackTrace.append(contentsOf: stack.components(separatedBy: .newlines))
            }
            diagnostics.append(Diagnostic(
                severity: .error,
                message: msg,
                fileURL: request.entryFile,
                line: Int(line),
                column: Int(col),
                source: "JavaScriptCore"
            ))
        }

        let logHandler: @convention(block) (JSValue) -> Void = { val in
            stdoutLines.append(val.toString() ?? "undefined")
        }
        let errHandler: @convention(block) (JSValue) -> Void = { val in
            stderrLines.append(val.toString() ?? "undefined")
        }

        context.setObject(unsafeBitCast(logHandler, to: AnyObject.self), forKeyedSubscript: "__zxLog" as NSString)
        context.setObject(unsafeBitCast(errHandler, to: AnyObject.self), forKeyedSubscript: "__zxErr" as NSString)
        context.evaluateScript("""
        var console = {
            log: function() { __zxLog(Array.prototype.slice.call(arguments).map(function(x){ return typeof x === 'object' ? JSON.stringify(x) : String(x); }).join(' ')); },
            info: function() { console.log.apply(console, arguments); },
            warn: function() { __zxErr('[WARN] ' + Array.prototype.slice.call(arguments).join(' ')); },
            error: function() { __zxErr('[ERROR] ' + Array.prototype.slice.call(arguments).join(' ')); }
        };
        """)

        let result = context.evaluateScript(jsSource, withSourceURL: request.entryFile)
        if context.exception == nil, let result, !result.isUndefined, stdoutLines.isEmpty {
            stdoutLines.append(result.toString() ?? "")
        }

        let exitCode: Int32 = diagnostics.contains { $0.severity == .error } ? 1 : 0
        return ExecutionOutput(
            exitCode: exitCode,
            stdout: stdoutLines.joined(separator: "\n"),
            stderr: stderrLines.joined(separator: "\n"),
            diagnostics: diagnostics,
            stackTrace: stackTrace,
            durationMs: elapsedMs(since: start)
        )
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("zx_js_selftest.ts")
        let code = """
        interface Pair { a: number; b: number; }
        function sum(p: Pair): number { return p.a + p.b; }
        console.log("JSC_OK:" + sum({ a: 20, b: 22 }));
        """
        try? code.write(to: temp, atomically: true, encoding: .utf8)
        let out = await run(ExecutionRequest(projectRoot: temp.deletingLastPathComponent(), entryFile: temp))
        try? FileManager.default.removeItem(at: temp)
        let ok = out.succeeded && out.stdout.contains("JSC_OK:42")
        return (ok, ok ? "JavaScriptCore + TS transpiler verified (JSC_OK:42)." : "Failed: \(out.stderr)")
    }

    private func validateJSSyntax(_ js: String, fileURL: URL) -> Diagnostic? {
        guard let ctx = JSContext() else { return nil }
        var captured: Diagnostic?
        ctx.exceptionHandler = { _, exc in
            let msg = exc?.toString() ?? "Syntax error"
            let line = Int(exc?.objectForKeyedSubscript("line")?.toInt32() ?? 1)
            let col = Int(exc?.objectForKeyedSubscript("column")?.toInt32() ?? 1)
            captured = Diagnostic(severity: .error, message: msg, fileURL: fileURL, line: line, column: col, source: "JavaScriptCore")
        }
        // Wrapping inside Function validates syntax without executing body
        let escaped = js
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")
            .replacingOccurrences(of: "${", with: "\\${")
        _ = ctx.evaluateScript("new Function(`\(escaped)`);")
        return captured
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

public enum TypeScriptTranspiler {
    public static func transpile(_ source: String, fileURL: URL) -> (javascript: String, diagnostics: [Diagnostic]) {
        var diagnostics: [Diagnostic] = []
        var outputLines: [String] = []
        let lines = source.components(separatedBy: .newlines)

        var braceBalance = 0
        var skippingInterfaceBlock = false
        var interfaceBraceDepth = 0

        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lineNum = idx + 1

            for ch in line {
                if ch == "{" { braceBalance += 1 }
                else if ch == "}" { braceBalance -= 1 }
            }

            if skippingInterfaceBlock {
                for ch in line {
                    if ch == "{" { interfaceBraceDepth += 1 }
                    else if ch == "}" { interfaceBraceDepth -= 1 }
                }
                if interfaceBraceDepth <= 0 {
                    skippingInterfaceBlock = false
                }
                outputLines.append("// \(trimmed)")
                continue
            }

            if trimmed.hasPrefix("interface ") || trimmed.hasPrefix("export interface ") {
                if trimmed.contains("{") {
                    interfaceBraceDepth = line.filter { $0 == "{" }.count - line.filter { $0 == "}" }.count
                    skippingInterfaceBlock = interfaceBraceDepth > 0
                }
                outputLines.append("// \(trimmed)")
                continue
            }

            if trimmed.hasPrefix("type ") || trimmed.hasPrefix("export type ") {
                outputLines.append("// \(trimmed)")
                continue
            }

            var processed = line
            // Strip `: TypeName` in function params/returns and variable annotations (`const x: Type = ...`)
            let patterns: [(String, String)] = [
                (#"\b(const|let|var)\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*[A-Za-z_][A-Za-z0-9_<>\[\]\s|&]*(?=\s*=)"#, "$1 $2"),
                (#"(\b[A-Za-z_][A-Za-z0-9_]*\??)\s*:\s*[A-Za-z_][A-Za-z0-9_<>\[\]\s|&]*(?=[,\)])"#, "$1"),
                (#"\)\s*:\s*[A-Za-z_][A-Za-z0-9_<>\[\]\s|&]*(?=\s*\{)"#, ")"),
                (#"\bas\s+[A-Za-z_][A-Za-z0-9_<>\[\]]*"#, ""),
                (#"\b(public|private|protected|readonly)\s+"#, "")
            ]
            for (pat, rep) in patterns {
                if let regex = try? NSRegularExpression(pattern: pat) {
                    let r = NSRange(processed.startIndex..<processed.endIndex, in: processed)
                    processed = regex.stringByReplacingMatches(in: processed, range: r, withTemplate: rep)
                }
            }
            if processed.hasPrefix("export ") {
                processed = String(processed.dropFirst("export ".count))
            }
            outputLines.append(processed)

            if braceBalance < 0 {
                diagnostics.append(Diagnostic(severity: .error, message: "Unexpected closing brace '}'.", fileURL: fileURL, line: lineNum, source: "TypeScript"))
                braceBalance = 0
            }
        }

        if braceBalance > 0 {
            diagnostics.append(Diagnostic(severity: .error, message: "Unclosed '{' in TypeScript file.", fileURL: fileURL, line: lines.count, source: "TypeScript"))
        }

        return (outputLines.joined(separator: "\n"), diagnostics)
    }
}
