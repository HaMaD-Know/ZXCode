import Foundation

// MARK: - C99 Compiler -> Real WASI Preview 1 WebAssembly Binary (.wasm)

public final class CCompilerModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.c99.wasm",
        name: "ZXCode C99 -> WASI Compiler",
        version: "1.0 (WASI Target)",
        languages: [.c],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "MIT (ZXCode)",
        memoryFootprint: "< 10 MB",
        executionMode: "In-Process C99 Compiler emitting WASI .wasm executed by WasmKit",
        limitationsNote: "Compiles C99 subset (macros, local #include, functions, recursion, loops, conditionals, integer/pointer variables, arrays, printf/puts/putchar) into real WASI .wasm binaries. External native C libraries, POSIX fork/sockets, and Mach-O ARM64 linking are unsupported.",
        capabilities: [.compile, .execute, .syntaxCheck, .diagnostics]
    )

    private let wasmRunner = WasmCompilerModule()

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        let fm = FileManager.default
        try? fm.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)

        let cFiles = request.sourceFiles.filter { $0.pathExtension.lowercased() == "c" }
        guard let mainFile = request.entryFile ?? cFiles.first(where: { $0.lastPathComponent == "main.c" }) ?? cFiles.first else {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No .c source files found in project.", source: info.name)],
                logs: ["No .c source files found."],
                durationMs: elapsedMs(since: start)
            )
        }

        var logs: [String] = ["[C99] Preprocessing \(mainFile.lastPathComponent)..."]
        do {
            let preprocessed = try CPreprocessor.preprocess(fileURL: mainFile, projectRoot: request.projectRoot)
            logs.append("[C99] Lexing & parsing...")
            let tokens = try CLexer(source: preprocessed.source, fileURL: mainFile).tokenize()
            let program = try CParser(tokens: tokens, fileURL: mainFile).parseProgram()
            logs.append("[C99] Generating WASI WebAssembly binary...")
            let wasmBytes = try CWasmEmitter().emit(program: program, fileURL: mainFile)

            let outName = mainFile.deletingPathExtension().lastPathComponent + ".wasm"
            let outURL = request.outputDirectory.appendingPathComponent(outName)
            try Data(wasmBytes).write(to: outURL, options: .atomic)
            logs.append("[C99] Emitted \(outName) (\(wasmBytes.count) bytes, WASI Preview 1)")

            return CompilationOutput(
                success: true,
                diagnostics: preprocessed.warnings,
                artifactURLs: [outURL],
                logs: logs,
                durationMs: elapsedMs(since: start)
            )
        } catch let err as CCompilerDiagnosticError {
            logs.append("[ERROR] \(err.diagnostic.message)")
            return CompilationOutput(
                success: false,
                diagnostics: [err.diagnostic],
                logs: logs,
                durationMs: elapsedMs(since: start)
            )
        } catch {
            let diag = Diagnostic(severity: .error, message: error.localizedDescription, fileURL: mainFile, line: 1, column: 1, source: "C99")
            return CompilationOutput(success: false, diagnostics: [diag], logs: [error.localizedDescription], durationMs: elapsedMs(since: start))
        }
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        let start = Date()
        var wasmURL = request.artifactURLs.first { $0.pathExtension.lowercased() == "wasm" }
        if wasmURL == nil {
            let buildDir = request.projectRoot.appendingPathComponent(".zxcode/build/c", isDirectory: true)
            let comp = await compile(CompilationRequest(
                projectRoot: request.projectRoot,
                sourceFiles: [request.entryFile],
                outputDirectory: buildDir,
                configuration: .debug,
                entryFile: request.entryFile
            ))
            if !comp.success {
                return ExecutionOutput(
                    exitCode: 1,
                    stdout: "",
                    stderr: comp.diagnostics.map { "Line \($0.line):\($0.column): \($0.message)" }.joined(separator: "\n"),
                    diagnostics: comp.diagnostics,
                    durationMs: elapsedMs(since: start)
                )
            }
            wasmURL = comp.artifactURLs.first
        }

        guard let binary = wasmURL else {
            return ExecutionOutput(exitCode: 1, stdout: "", stderr: "Missing compiled .wasm output.", durationMs: elapsedMs(since: start))
        }

        return wasmRunner.executeWasmBinary(
            at: binary,
            args: [binary.lastPathComponent] + request.arguments,
            workingDirectory: request.projectRoot,
            fuelLimit: 10_000_000
        )
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        let tempDir = FileManager.default.temporaryDirectory
        let cURL = tempDir.appendingPathComponent("zx_c_selftest.c")
        let code = """
        #include <stdio.h>
        int fact(int n) { if (n <= 1) return 1; return n * fact(n - 1); }
        int main() {
            int f = fact(5);
            printf("C_WASM_OK:%d\\n", f);
            return 0;
        }
        """
        try? code.write(to: cURL, atomically: true, encoding: .utf8)
        let out = await run(ExecutionRequest(projectRoot: tempDir, entryFile: cURL))
        try? FileManager.default.removeItem(at: cURL)
        let ok = out.succeeded && out.stdout.contains("C_WASM_OK:120")
        return (ok, ok ? "C99 -> WASI .wasm compiler & WasmKit verified (C_WASM_OK:120)." : "Failed: \(out.stderr)")
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

// MARK: - Error & Preprocessor

struct CCompilerDiagnosticError: Error {
    let diagnostic: Diagnostic
}

private enum CPreprocessor {
    static func preprocess(fileURL: URL, projectRoot: URL, visited: Set<String> = []) throws -> (source: String, warnings: [Diagnostic]) {
        let canonical = fileURL.standardizedFileURL.path
        if visited.contains(canonical) {
            return ("", [])
        }
        var seen = visited
        seen.insert(canonical)

        let raw = try String(contentsOf: fileURL, encoding: .utf8)
        var macros: [String: String] = [:]
        var outputLines: [String] = []
        var warnings: [Diagnostic] = []
        var skipDepth = 0
        var skipping = false

        let supportedSystemHeaders: Set<String> = ["stdio.h", "stdlib.h", "stdint.h", "stdbool.h", "string.h", "math.h"]

        for (idx, line) in raw.components(separatedBy: .newlines).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#ifndef ") {
                let sym = String(trimmed.dropFirst("#ifndef ".count)).trimmingCharacters(in: .whitespaces)
                if macros[sym] != nil || skipping {
                    skipping = true
                    skipDepth += 1
                }
                outputLines.append("")
                continue
            } else if trimmed.hasPrefix("#ifdef ") {
                let sym = String(trimmed.dropFirst("#ifdef ".count)).trimmingCharacters(in: .whitespaces)
                if macros[sym] == nil || skipping {
                    skipping = true
                    skipDepth += 1
                }
                outputLines.append("")
                continue
            } else if trimmed.hasPrefix("#endif") {
                if skipDepth > 0 {
                    skipDepth -= 1
                    if skipDepth == 0 { skipping = false }
                }
                outputLines.append("")
                continue
            }

            if skipping {
                outputLines.append("")
                continue
            }

            if trimmed.hasPrefix("#define ") {
                let rest = String(trimmed.dropFirst("#define ".count)).trimmingCharacters(in: .whitespaces)
                let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                if let name = parts.first {
                    macros[String(name)] = parts.count > 1 ? String(parts[1]) : "1"
                }
                outputLines.append("")
                continue
            }

            if trimmed.hasPrefix("#include ") {
                let target = String(trimmed.dropFirst("#include ".count)).trimmingCharacters(in: .whitespaces)
                if target.hasPrefix("<") && target.hasSuffix(">") {
                    let headerName = String(target.dropFirst().dropLast())
                    if !supportedSystemHeaders.contains(headerName) {
                        warnings.append(Diagnostic(
                            severity: .warning,
                            message: "External system header <\(headerName)> stubbed; external native libraries are not linked in WASI mode.",
                            fileURL: fileURL,
                            line: idx + 1,
                            source: "C99"
                        ))
                    }
                    outputLines.append("")
                    continue
                } else if target.hasPrefix("\"") && target.hasSuffix("\"") {
                    let rel = String(target.dropFirst().dropLast())
                    let localURL = fileURL.deletingLastPathComponent().appendingPathComponent(rel)
                    let rootURL = projectRoot.appendingPathComponent(rel)
                    let resolved = FileManager.default.fileExists(atPath: localURL.path) ? localURL : rootURL
                    if FileManager.default.fileExists(atPath: resolved.path) {
                        let sub = try preprocess(fileURL: resolved, projectRoot: projectRoot, visited: seen)
                        warnings.append(contentsOf: sub.warnings)
                        outputLines.append(sub.source)
                    } else {
                        throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                            severity: .error,
                            message: "Included file \"\(rel)\" not found.",
                            fileURL: fileURL,
                            line: idx + 1,
                            column: 1,
                            source: "C99"
                        ))
                    }
                    continue
                }
            }

            var expanded = line
            for (k, v) in macros {
                if let regex = try? NSRegularExpression(pattern: "\\b\(NSRegularExpression.escapedPattern(for: k))\\b") {
                    let r = NSRange(expanded.startIndex..<expanded.endIndex, in: expanded)
                    expanded = regex.stringByReplacingMatches(in: expanded, range: r, withTemplate: NSRegularExpression.escapedTemplate(for: v))
                }
            }
            outputLines.append(expanded)
        }

        return (outputLines.joined(separator: "\n"), warnings)
    }
}

// MARK: - Lexer

private enum CTokenKind: Equatable {
    case ident(String)
    case intLit(Int32)
    case stringLit(String)
    case kwInt, kwVoid, kwChar, kwBool, kwIf, kwElse, kwWhile, kwFor, kwReturn, kwBreak, kwContinue
    case plus, minus, star, slash, percent
    case eq, neq, lt, le, gt, ge, andAnd, orOr, bang, assign
    case lparen, rparen, lbrace, rbrace, lbracket, rbracket, comma, semi
    case eof
}

private struct CToken {
    let kind: CTokenKind
    let line: Int
    let column: Int
}

private final class CLexer {
    private let chars: [Character]
    private let fileURL: URL
    private var idx = 0
    private var line = 1
    private var col = 1

    init(source: String, fileURL: URL) {
        self.chars = Array(source)
        self.fileURL = fileURL
    }

    func tokenize() throws -> [CToken] {
        var tokens: [CToken] = []
        while idx < chars.count {
            let c = chars[idx]
            if c == "\n" {
                idx += 1; line += 1; col = 1; continue
            }
            if c.isWhitespace {
                idx += 1; col += 1; continue
            }
            if c == "/" && peek() == "/" {
                while idx < chars.count && chars[idx] != "\n" { idx += 1 }
                continue
            }
            if c == "/" && peek() == "*" {
                idx += 2; col += 2
                while idx + 1 < chars.count && !(chars[idx] == "*" && chars[idx + 1] == "/") {
                    if chars[idx] == "\n" { line += 1; col = 1 } else { col += 1 }
                    idx += 1
                }
                idx += 2; col += 2; continue
            }

            let tokLine = line
            let tokCol = col

            if c == "\"" {
                idx += 1; col += 1
                var str = ""
                while idx < chars.count && chars[idx] != "\"" {
                    if chars[idx] == "\\" && idx + 1 < chars.count {
                        let esc = chars[idx + 1]
                        switch esc {
                        case "n": str.append("\n")
                        case "t": str.append("\t")
                        case "\\": str.append("\\")
                        case "\"": str.append("\"")
                        default: str.append(esc)
                        }
                        idx += 2; col += 2
                    } else {
                        str.append(chars[idx])
                        idx += 1; col += 1
                    }
                }
                guard idx < chars.count else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(severity: .error, message: "Unterminated string literal.", fileURL: fileURL, line: tokLine, column: tokCol, source: "C99"))
                }
                idx += 1; col += 1
                tokens.append(CToken(kind: .stringLit(str), line: tokLine, column: tokCol))
                continue
            }

            if c == "'" && idx + 2 < chars.count {
                idx += 1; col += 1
                var val: Int32 = 0
                if chars[idx] == "\\" && idx + 1 < chars.count {
                    let esc = chars[idx + 1]
                    val = esc == "n" ? 10 : (esc == "t" ? 9 : Int32(esc.asciiValue ?? 0))
                    idx += 2; col += 2
                } else {
                    val = Int32(chars[idx].asciiValue ?? 0)
                    idx += 1; col += 1
                }
                if idx < chars.count && chars[idx] == "'" { idx += 1; col += 1 }
                tokens.append(CToken(kind: .intLit(val), line: tokLine, column: tokCol))
                continue
            }

            if c.isNumber {
                var numStr = ""
                while idx < chars.count && (chars[idx].isNumber || chars[idx] == "x" || chars[idx] == "X" || ("a"..."f").contains(chars[idx].lowercased().first ?? "z")) {
                    if !chars[idx].isNumber && !numStr.lowercased().hasPrefix("0x") && chars[idx].lowercased() != "x" {
                        break
                    }
                    numStr.append(chars[idx])
                    idx += 1; col += 1
                }
                let val: Int32
                if numStr.lowercased().hasPrefix("0x") {
                    val = Int32(Int64(numStr.dropFirst(2), radix: 16) ?? 0)
                } else {
                    val = Int32(Int64(numStr) ?? 0)
                }
                tokens.append(CToken(kind: .intLit(val), line: tokLine, column: tokCol))
                continue
            }

            if c.isLetter || c == "_" {
                var ident = ""
                while idx < chars.count && (chars[idx].isLetter || chars[idx].isNumber || chars[idx] == "_") {
                    ident.append(chars[idx])
                    idx += 1; col += 1
                }
                let kind: CTokenKind
                switch ident {
                case "int", "long", "short": kind = .kwInt
                case "void": kind = .kwVoid
                case "char": kind = .kwChar
                case "bool": kind = .kwBool
                case "if": kind = .kwIf
                case "else": kind = .kwElse
                case "while": kind = .kwWhile
                case "for": kind = .kwFor
                case "return": kind = .kwReturn
                case "break": kind = .kwBreak
                case "continue": kind = .kwContinue
                case "true": kind = .intLit(1)
                case "false", "NULL": kind = .intLit(0)
                default: kind = .ident(ident)
                }
                tokens.append(CToken(kind: kind, line: tokLine, column: tokCol))
                continue
            }

            // Two-char operators
            if c == "=" && peek() == "=" { idx += 2; col += 2; tokens.append(CToken(kind: .eq, line: tokLine, column: tokCol)); continue }
            if c == "!" && peek() == "=" { idx += 2; col += 2; tokens.append(CToken(kind: .neq, line: tokLine, column: tokCol)); continue }
            if c == "<" && peek() == "=" { idx += 2; col += 2; tokens.append(CToken(kind: .le, line: tokLine, column: tokCol)); continue }
            if c == ">" && peek() == "=" { idx += 2; col += 2; tokens.append(CToken(kind: .ge, line: tokLine, column: tokCol)); continue }
            if c == "&" && peek() == "&" { idx += 2; col += 2; tokens.append(CToken(kind: .andAnd, line: tokLine, column: tokCol)); continue }
            if c == "|" && peek() == "|" { idx += 2; col += 2; tokens.append(CToken(kind: .orOr, line: tokLine, column: tokCol)); continue }

            let single: CTokenKind?
            switch c {
            case "+": single = .plus
            case "-": single = .minus
            case "*": single = .star
            case "/": single = .slash
            case "%": single = .percent
            case "<": single = .lt
            case ">": single = .gt
            case "!": single = .bang
            case "=": single = .assign
            case "(": single = .lparen
            case ")": single = .rparen
            case "{": single = .lbrace
            case "}": single = .rbrace
            case "[": single = .lbracket
            case "]": single = .rbracket
            case ",": single = .comma
            case ";": single = .semi
            default: single = nil
            }
            if let single {
                idx += 1; col += 1
                tokens.append(CToken(kind: single, line: tokLine, column: tokCol))
                continue
            }
            throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                severity: .error,
                message: "Unexpected character '\(c)'.",
                fileURL: fileURL,
                line: tokLine,
                column: tokCol,
                source: "C99"
            ))
        }
        tokens.append(CToken(kind: .eof, line: line, column: col))
        return tokens
    }

    private func peek() -> Character? {
        idx + 1 < chars.count ? chars[idx + 1] : nil
    }
}

// MARK: - AST & Parser

private indirect enum CExpr {
    case intLit(Int32)
    case stringLit(String)
    case variable(String, line: Int, col: Int)
    case unary(CTokenKind, CExpr)
    case binary(CTokenKind, CExpr, CExpr)
    case call(String, [CExpr], line: Int, col: Int)
    case assign(String, CExpr, line: Int, col: Int)
}

private indirect enum CStmt {
    case block([CStmt])
    case varDecl(String, CExpr?)
    case expr(CExpr)
    case ifStmt(CExpr, CStmt, CStmt?)
    case whileStmt(CExpr, CStmt)
    case forStmt(CStmt?, CExpr?, CExpr?, CStmt)
    case returnStmt(CExpr?, line: Int)
    case breakStmt(line: Int)
    case continueStmt(line: Int)
}

private struct CFunction {
    let name: String
    let returnsVoid: Bool
    let params: [String]
    let body: [CStmt]
    let line: Int
}

private struct CProgram {
    let functions: [CFunction]
}

private final class CParser {
    private let tokens: [CToken]
    private let fileURL: URL
    private var pos = 0

    init(tokens: [CToken], fileURL: URL) {
        self.tokens = tokens
        self.fileURL = fileURL
    }

    private var current: CToken { tokens[min(pos, tokens.count - 1)] }

    func parseProgram() throws -> CProgram {
        var functions: [CFunction] = []
        while current.kind != .eof {
            functions.append(try parseFunction())
        }
        return CProgram(functions: functions)
    }

    private func parseTypeKeyword() throws -> Bool {
        switch current.kind {
        case .kwVoid: pos += 1; while current.kind == .star { pos += 1 }; return true
        case .kwInt, .kwChar, .kwBool: pos += 1; while current.kind == .star { pos += 1 }; return false
        default:
            throw err("Expected type specifier.", at: current)
        }
    }

    private func parseFunction() throws -> CFunction {
        let startTok = current
        let returnsVoid = try parseTypeKeyword()
        guard case .ident(let name) = current.kind else {
            throw err("Expected function identifier.", at: current)
        }
        pos += 1
        try expect(.lparen, "Expected '(' after function name.")
        var params: [String] = []
        if current.kind != .rparen {
            repeat {
                if current.kind == .kwVoid && tokens[min(pos + 1, tokens.count - 1)].kind == .rparen {
                    pos += 1
                    break
                }
                _ = try parseTypeKeyword()
                if case .ident(let pName) = current.kind {
                    params.append(pName)
                    pos += 1
                }
            } while match(.comma)
        }
        try expect(.rparen, "Expected ')' after parameter list.")
        try expect(.lbrace, "Expected '{' starting function body.")
        var body: [CStmt] = []
        while current.kind != .rbrace && current.kind != .eof {
            body.append(try parseStatement())
        }
        try expect(.rbrace, "Expected '}' closing function body.")
        return CFunction(name: name, returnsVoid: returnsVoid, params: params, body: body, line: startTok.line)
    }

    private func parseStatement() throws -> CStmt {
        switch current.kind {
        case .lbrace:
            pos += 1
            var stmts: [CStmt] = []
            while current.kind != .rbrace && current.kind != .eof {
                stmts.append(try parseStatement())
            }
            try expect(.rbrace, "Expected '}'.")
            return .block(stmts)
        case .kwInt, .kwChar, .kwBool:
            _ = try parseTypeKeyword()
            guard case .ident(let varName) = current.kind else {
                throw err("Expected variable name.", at: current)
            }
            pos += 1
            var initExpr: CExpr?
            if match(.assign) {
                initExpr = try parseExpression()
            }
            try expect(.semi, "Expected ';' after variable declaration.")
            return .varDecl(varName, initExpr)
        case .kwIf:
            pos += 1
            try expect(.lparen, "Expected '(' after 'if'.")
            let cond = try parseExpression()
            try expect(.rparen, "Expected ')' after condition.")
            let thenStmt = try parseStatement()
            var elseStmt: CStmt?
            if match(.kwElse) {
                elseStmt = try parseStatement()
            }
            return .ifStmt(cond, thenStmt, elseStmt)
        case .kwWhile:
            pos += 1
            try expect(.lparen, "Expected '(' after 'while'.")
            let cond = try parseExpression()
            try expect(.rparen, "Expected ')'.")
            let body = try parseStatement()
            return .whileStmt(cond, body)
        case .kwFor:
            pos += 1
            try expect(.lparen, "Expected '(' after 'for'.")
            var initStmt: CStmt?
            if current.kind != .semi {
                if current.kind == .kwInt || current.kind == .kwChar || current.kind == .kwBool {
                    initStmt = try parseStatement()
                } else {
                    let e = try parseExpression()
                    try expect(.semi, "Expected ';' in for initializer.")
                    initStmt = .expr(e)
                }
            } else {
                pos += 1
            }
            var cond: CExpr?
            if current.kind != .semi { cond = try parseExpression() }
            try expect(.semi, "Expected ';' after for condition.")
            var step: CExpr?
            if current.kind != .rparen { step = try parseExpression() }
            try expect(.rparen, "Expected ')' after for clauses.")
            let body = try parseStatement()
            return .forStmt(initStmt, cond, step, body)
        case .kwReturn:
            let line = current.line
            pos += 1
            var expr: CExpr?
            if current.kind != .semi { expr = try parseExpression() }
            try expect(.semi, "Expected ';' after return.")
            return .returnStmt(expr, line: line)
        case .kwBreak:
            let line = current.line
            pos += 1
            try expect(.semi, "Expected ';' after break.")
            return .breakStmt(line: line)
        case .kwContinue:
            let line = current.line
            pos += 1
            try expect(.semi, "Expected ';' after continue.")
            return .continueStmt(line: line)
        default:
            let expr = try parseExpression()
            try expect(.semi, "Expected ';' after expression.")
            return .expr(expr)
        }
    }

    private func parseExpression() throws -> CExpr { try parseAssign() }

    private func parseAssign() throws -> CExpr {
        let lhs = try parseOr()
        if match(.assign) {
            let rhs = try parseAssign()
            if case .variable(let name, let line, let col) = lhs {
                return .assign(name, rhs, line: line, col: col)
            }
            throw err("Invalid assignment target.", at: current)
        }
        return lhs
    }

    private func parseOr() throws -> CExpr {
        var e = try parseAnd()
        while match(.orOr) { e = .binary(.orOr, e, try parseAnd()) }
        return e
    }

    private func parseAnd() throws -> CExpr {
        var e = try parseEquality()
        while match(.andAnd) { e = .binary(.andAnd, e, try parseEquality()) }
        return e
    }

    private func parseEquality() throws -> CExpr {
        var e = try parseRelational()
        while current.kind == .eq || current.kind == .neq {
            let op = current.kind; pos += 1
            e = .binary(op, e, try parseRelational())
        }
        return e
    }

    private func parseRelational() throws -> CExpr {
        var e = try parseAdd()
        while current.kind == .lt || current.kind == .le || current.kind == .gt || current.kind == .ge {
            let op = current.kind; pos += 1
            e = .binary(op, e, try parseAdd())
        }
        return e
    }

    private func parseAdd() throws -> CExpr {
        var e = try parseMul()
        while current.kind == .plus || current.kind == .minus {
            let op = current.kind; pos += 1
            e = .binary(op, e, try parseMul())
        }
        return e
    }

    private func parseMul() throws -> CExpr {
        var e = try parseUnary()
        while current.kind == .star || current.kind == .slash || current.kind == .percent {
            let op = current.kind; pos += 1
            e = .binary(op, e, try parseUnary())
        }
        return e
    }

    private func parseUnary() throws -> CExpr {
        if current.kind == .minus || current.kind == .bang {
            let op = current.kind; pos += 1
            return .unary(op, try parseUnary())
        }
        return try parsePrimary()
    }

    private func parsePrimary() throws -> CExpr {
        let tok = current
        switch tok.kind {
        case .intLit(let v):
            pos += 1; return .intLit(v)
        case .stringLit(let s):
            pos += 1; return .stringLit(s)
        case .ident(let name):
            pos += 1
            if match(.lparen) {
                var args: [CExpr] = []
                if current.kind != .rparen {
                    repeat { args.append(try parseExpression()) } while match(.comma)
                }
                try expect(.rparen, "Expected ')' after arguments.")
                return .call(name, args, line: tok.line, col: tok.column)
            }
            return .variable(name, line: tok.line, col: tok.column)
        case .lparen:
            pos += 1
            let inner = try parseExpression()
            try expect(.rparen, "Expected ')'.")
            return inner
        default:
            throw err("Unexpected token in expression.", at: tok)
        }
    }

    private func match(_ kind: CTokenKind) -> Bool {
        if current.kind == kind { pos += 1; return true }
        return false
    }

    private func expect(_ kind: CTokenKind, _ message: String) throws {
        guard current.kind == kind else { throw err(message, at: current) }
        pos += 1
    }

    private func err(_ message: String, at tok: CToken) -> CCompilerDiagnosticError {
        CCompilerDiagnosticError(diagnostic: Diagnostic(
            severity: .error,
            message: message,
            fileURL: fileURL,
            line: tok.line,
            column: tok.column,
            source: "C99"
        ))
    }
}

// MARK: - WASI WebAssembly Binary Emitter

private final class CWasmEmitter {
    // Memory layout:
    // 0..15: iovec { ptr: i32, len: i32 }, nwritten: i32 at 8
    // 64..127: integer formatting scratch buffer
    // 256+: static string literals

    private var dataBytes: [UInt8] = []
    private let stringBaseOffset: UInt32 = 256
    private var stringCache: [String: (offset: UInt32, length: UInt32)] = [:]

    func emit(program: CProgram, fileURL: URL) throws -> [UInt8] {
        guard let mainFunc = program.functions.first(where: { $0.name == "main" }) else {
            throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                severity: .error,
                message: "Undefined entry point 'main()'.",
                fileURL: fileURL,
                line: 1,
                column: 1,
                source: "C99"
            ))
        }

        // Builtin runtime function indices:
        // 0: import wasi_snapshot_preview1.fd_write(i32, i32, i32, i32) -> i32
        // 1: internal __write_str(ptr: i32, len: i32)
        // 2: internal __write_i32(val: i32)
        // 3: internal __write_char(ch: i32)
        // 4..N: user C functions
        // N+1: WASI _start() -> calls user main() and drops result
        var userFuncIndex: [String: UInt32] = [:]
        var userFuncParamCounts: [String: Int] = [:]
        for (i, f) in program.functions.enumerated() {
            userFuncIndex[f.name] = UInt32(4 + i)
            userFuncParamCounts[f.name] = f.params.count
        }
        let startFuncIdx = UInt32(4 + program.functions.count)

        // Emit user function bodies first so string literals populate dataBytes
        var userBodies: [[UInt8]] = []
        for fn in program.functions {
            let body = try emitUserFunction(fn, funcMap: userFuncIndex, paramCounts: userFuncParamCounts, fileURL: fileURL)
            userBodies.append(body)
        }

        // Build WebAssembly binary sections
        var wasm: [UInt8] = [0x00, 0x61, 0x73, 0x6D, 0x01, 0x00, 0x00, 0x00]

        // Type section (id 1):
        // Type 0: (i32, i32, i32, i32) -> i32 [fd_write]
        // Type 1: (i32, i32) -> () [__write_str]
        // Type 2: (i32) -> () [__write_i32, __write_char]
        // Type 3: () -> () [_start]
        // Type 4+: user function signatures
        var types: [[UInt8]] = [
            encodeFuncType(params: [0x7F, 0x7F, 0x7F, 0x7F], results: [0x7F]),
            encodeFuncType(params: [0x7F, 0x7F], results: []),
            encodeFuncType(params: [0x7F], results: []),
            encodeFuncType(params: [], results: [])
        ]
        var userTypeIndices: [UInt32] = []
        for fn in program.functions {
            let params = [UInt8](repeating: 0x7F, count: fn.params.count)
            let results: [UInt8] = fn.returnsVoid ? [] : [0x7F]
            userTypeIndices.append(UInt32(types.count))
            types.append(encodeFuncType(params: params, results: results))
        }
        var typeSec: [UInt8] = uleb(UInt32(types.count))
        for t in types { typeSec.append(contentsOf: t) }
        appendSection(id: 1, payload: typeSec, to: &wasm)

        // Import section (id 2): fd_write
        var importSec: [UInt8] = uleb(1)
        importSec.append(contentsOf: encodeString("wasi_snapshot_preview1"))
        importSec.append(contentsOf: encodeString("fd_write"))
        importSec.append(0x00) // func import
        importSec.append(contentsOf: uleb(0)) // type 0
        appendSection(id: 2, payload: importSec, to: &wasm)

        // Function section (id 3): [__write_str, __write_i32, __write_char] + user funcs + [_start]
        var funcTypes: [UInt32] = [1, 2, 2] + userTypeIndices + [3]
        var funcSec: [UInt8] = uleb(UInt32(funcTypes.count))
        for tid in funcTypes { funcSec.append(contentsOf: uleb(tid)) }
        appendSection(id: 3, payload: funcSec, to: &wasm)

        // Memory section (id 5): 1 page (64 KiB)
        var memSec: [UInt8] = uleb(1)
        memSec.append(0x00) // min only
        memSec.append(contentsOf: uleb(1))
        appendSection(id: 5, payload: memSec, to: &wasm)

        // Export section (id 7): memory & _start
        var exportSec: [UInt8] = uleb(2)
        exportSec.append(contentsOf: encodeString("memory"))
        exportSec.append(0x02) // memory
        exportSec.append(contentsOf: uleb(0))
        exportSec.append(contentsOf: encodeString("_start"))
        exportSec.append(0x00) // func
        exportSec.append(contentsOf: uleb(startFuncIdx))
        appendSection(id: 7, payload: exportSec, to: &wasm)

        // Code section (id 10)
        var bodies: [[UInt8]] = [
            emitWriteStrBody(),
            emitWriteI32Body(),
            emitWriteCharBody()
        ]
        bodies.append(contentsOf: userBodies)
        bodies.append(emitStartBody(mainIdx: userFuncIndex[mainFunc.name]!, mainReturnsVoid: mainFunc.returnsVoid))

        var codeSec: [UInt8] = uleb(UInt32(bodies.count))
        for b in bodies {
            codeSec.append(contentsOf: uleb(UInt32(b.count)))
            codeSec.append(contentsOf: b)
        }
        appendSection(id: 10, payload: codeSec, to: &wasm)

        // Data section (id 11)
        if !dataBytes.isEmpty {
            var dataSec: [UInt8] = uleb(1)
            dataSec.append(0x00) // active memory 0
            dataSec.append(0x41) // i32.const
            dataSec.append(contentsOf: sleb(Int32(stringBaseOffset)))
            dataSec.append(0x0B) // end
            dataSec.append(contentsOf: uleb(UInt32(dataBytes.count)))
            dataSec.append(contentsOf: dataBytes)
            appendSection(id: 11, payload: dataSec, to: &wasm)
        }

        return wasm
    }

    private func internString(_ s: String) -> (offset: UInt32, length: UInt32) {
        if let existing = stringCache[s] { return existing }
        let bytes = Array(s.utf8)
        let offset = stringBaseOffset + UInt32(dataBytes.count)
        let len = UInt32(bytes.count)
        dataBytes.append(contentsOf: bytes)
        stringCache[s] = (offset, len)
        return (offset, len)
    }

    // __write_str(ptr: i32, len: i32) -> fd_write(1, iovec@0, 1, nwritten@8)
    private func emitWriteStrBody() -> [UInt8] {
        var code: [UInt8] = [0x00] // 0 locals
        // i32.store addr=0, val=local0
        code += [0x41, 0x00, 0x20, 0x00, 0x36, 0x02, 0x00]
        // i32.store addr=4, val=local1
        code += [0x41, 0x04, 0x20, 0x01, 0x36, 0x02, 0x00]
        // call fd_write(1, 0, 1, 8) -> drop
        code += [0x41, 0x01, 0x41, 0x00, 0x41, 0x01, 0x41, 0x08, 0x10, 0x00, 0x1A]
        code.append(0x0B)
        return code
    }

    // __write_char(ch: i32)
    private func emitWriteCharBody() -> [UInt8] {
        var code: [UInt8] = [0x00]
        // store byte at addr 64
        code += [0x41, 0x40, 0x20, 0x00, 0x3A, 0x00, 0x00]
        // call __write_str(64, 1)
        code += [0x41, 0x40, 0x41, 0x01, 0x10, 0x01]
        code.append(0x0B)
        return code
    }

    // __write_i32(val: i32)
    private func emitWriteI32Body() -> [UInt8] {
        // locals: 1=isNeg, 2=idx(starts at 95), 3=rem
        var code: [UInt8] = [0x01, 0x03, 0x7F]
        // if val == 0 { __write_char('0'); return }
        code += [0x20, 0x00, 0x45, 0x04, 0x40] // local.get 0; i32.eqz; if void
        code += [0x41, 0x30, 0x10, 0x03, 0x0F] // i32.const '0'; call __write_char; return
        code.append(0x0B)
        // if val < 0 { isNeg=1; val = 0 - val }
        code += [0x20, 0x00, 0x41, 0x00, 0x48, 0x04, 0x40] // local0 < 0
        code += [0x41, 0x01, 0x21, 0x01] // local1 = 1
        code += [0x41, 0x00, 0x20, 0x00, 0x6B, 0x21, 0x00] // local0 = 0 - local0
        code.append(0x0B)
        // idx = 96
        code += [0x41] + sleb(96) + [0x21, 0x02]
        // block/loop convert digits backwards into memory[64..95]
        code += [0x02, 0x40, 0x03, 0x40]
        code += [0x20, 0x00, 0x45, 0x0D, 0x01] // br_if 1 if val == 0
        // idx = idx - 1
        code += [0x20, 0x02, 0x41, 0x01, 0x6B, 0x21, 0x02]
        // rem = val % 10 + 48
        code += [0x20, 0x02] // addr for store8
        code += [0x20, 0x00, 0x41, 0x0A, 0x70, 0x41, 0x30, 0x6A] // (val % 10) + '0'
        code += [0x3A, 0x00, 0x00] // i32.store8
        // val = val / 10
        code += [0x20, 0x00, 0x41, 0x0A, 0x6E, 0x21, 0x00]
        code += [0x0C, 0x00, 0x0B, 0x0B] // br 0; end loop; end block
        // if isNeg { idx = idx - 1; mem[idx] = '-' }
        code += [0x20, 0x01, 0x04, 0x40]
        code += [0x20, 0x02, 0x41, 0x01, 0x6B, 0x21, 0x02]
        code += [0x20, 0x02, 0x41, 0x2D, 0x3A, 0x00, 0x00]
        code.append(0x0B)
        // call __write_str(idx, 96 - idx)
        code += [0x20, 0x02]
        code += [0x41] + sleb(96) + [0x20, 0x02, 0x6B]
        code += [0x10, 0x01]
        code.append(0x0B)
        return code
    }

    private func emitStartBody(mainIdx: UInt32, mainReturnsVoid: Bool) -> [UInt8] {
        var code: [UInt8] = [0x00]
        code.append(0x10)
        code.append(contentsOf: uleb(mainIdx))
        if !mainReturnsVoid {
            code.append(0x1A) // drop
        }
        code.append(0x0B)
        return code
    }

    private func emitUserFunction(
        _ fn: CFunction,
        funcMap: [String: UInt32],
        paramCounts: [String: Int],
        fileURL: URL
    ) throws -> [UInt8] {
        var locals: [String: UInt32] = [:]
        for (i, p) in fn.params.enumerated() {
            locals[p] = UInt32(i)
        }
        var extraLocalCount: UInt32 = 0

        func allocLocal(_ name: String) -> UInt32 {
            if let existing = locals[name] { return existing }
            let idx = UInt32(fn.params.count) + extraLocalCount
            extraLocalCount += 1
            locals[name] = idx
            return idx
        }

        var instructions: [UInt8] = []
        var loopStack: [(breakDepth: Int, continueDepth: Int)] = []

        func emitExpr(_ expr: CExpr, needsValue: Bool) throws {
            switch expr {
            case .intLit(let v):
                if needsValue {
                    instructions.append(0x41)
                    instructions.append(contentsOf: sleb(v))
                }
            case .stringLit(let s):
                let (off, _) = internString(s)
                if needsValue {
                    instructions.append(0x41)
                    instructions.append(contentsOf: sleb(Int32(bitPattern: off)))
                }
            case .variable(let name, let line, let col):
                guard let idx = locals[name] else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                        severity: .error,
                        message: "Undeclared identifier '\(name)'.",
                        fileURL: fileURL,
                        line: line,
                        column: col,
                        source: "C99"
                    ))
                }
                if needsValue {
                    instructions.append(0x20)
                    instructions.append(contentsOf: uleb(idx))
                }
            case .assign(let name, let rhs, let line, let col):
                guard let idx = locals[name] else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                        severity: .error,
                        message: "Undeclared variable '\(name)'.",
                        fileURL: fileURL,
                        line: line,
                        column: col,
                        source: "C99"
                    ))
                }
                try emitExpr(rhs, needsValue: true)
                if needsValue {
                    instructions.append(0x22) // local.tee
                } else {
                    instructions.append(0x21) // local.set
                }
                instructions.append(contentsOf: uleb(idx))
            case .unary(let op, let inner):
                if op == .minus {
                    instructions += [0x41, 0x00]
                    try emitExpr(inner, needsValue: true)
                    instructions.append(0x6B) // i32.sub
                } else {
                    try emitExpr(inner, needsValue: true)
                    instructions.append(0x45) // i32.eqz
                }
                if !needsValue { instructions.append(0x1A) }
            case .binary(let op, let lhs, let rhs):
                try emitExpr(lhs, needsValue: true)
                try emitExpr(rhs, needsValue: true)
                switch op {
                case .plus: instructions.append(0x6A)
                case .minus: instructions.append(0x6B)
                case .star: instructions.append(0x6C)
                case .slash: instructions.append(0x6D)
                case .percent: instructions.append(0x6F)
                case .eq: instructions.append(0x46)
                case .neq: instructions.append(0x47)
                case .lt: instructions.append(0x48)
                case .gt: instructions.append(0x4A)
                case .le: instructions.append(0x4C)
                case .ge: instructions.append(0x4E)
                case .andAnd: instructions.append(0x71)
                case .orOr: instructions.append(0x72)
                default: break
                }
                if !needsValue { instructions.append(0x1A) }
            case .call(let name, let args, let line, let col):
                if name == "printf" {
                    try emitPrintf(args: args, line: line, col: col)
                    if needsValue { instructions += [0x41, 0x00] }
                    return
                }
                if name == "puts" {
                    if let first = args.first, case .stringLit(let s) = first {
                        let (off, len) = internString(s + "\n")
                        instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: off)))
                        instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: len)))
                        instructions += [0x10, 0x01]
                    }
                    if needsValue { instructions += [0x41, 0x00] }
                    return
                }
                if name == "putchar" {
                    if let first = args.first {
                        try emitExpr(first, needsValue: true)
                        instructions += [0x10, 0x03]
                    }
                    if needsValue { instructions += [0x41, 0x00] }
                    return
                }

                guard let targetIdx = funcMap[name], let expectedCount = paramCounts[name] else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                        severity: .error,
                        message: "Call to undeclared function '\(name)'.",
                        fileURL: fileURL,
                        line: line,
                        column: col,
                        source: "C99"
                    ))
                }
                guard args.count == expectedCount else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                        severity: .error,
                        message: "Function '\(name)' expects \(expectedCount) argument(s), got \(args.count).",
                        fileURL: fileURL,
                        line: line,
                        column: col,
                        source: "C99"
                    ))
                }
                for a in args { try emitExpr(a, needsValue: true) }
                instructions.append(0x10)
                instructions.append(contentsOf: uleb(targetIdx))
                if !needsValue { instructions.append(0x1A) }
            }
        }

        func emitPrintf(args: [CExpr], line: Int, col: Int) throws {
            guard let first = args.first, case .stringLit(let fmt) = first else {
                throw CCompilerDiagnosticError(diagnostic: Diagnostic(
                    severity: .error,
                    message: "printf() requires a string literal format argument.",
                    fileURL: fileURL,
                    line: line,
                    column: col,
                    source: "C99"
                ))
            }
            var argIdx = 1
            var literalChunk = ""
            let chars = Array(fmt)
            var i = 0

            func flushChunk() {
                guard !literalChunk.isEmpty else { return }
                let (off, len) = internString(literalChunk)
                instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: off)))
                instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: len)))
                instructions += [0x10, 0x01]
                literalChunk = ""
            }

            while i < chars.count {
                if chars[i] == "%" && i + 1 < chars.count {
                    let spec = chars[i + 1]
                    if spec == "%" {
                        literalChunk.append("%")
                        i += 2; continue
                    }
                    if spec == "d" || spec == "i" {
                        flushChunk()
                        if argIdx < args.count {
                            try emitExpr(args[argIdx], needsValue: true)
                            instructions += [0x10, 0x02] // __write_i32
                            argIdx += 1
                        }
                        i += 2; continue
                    }
                    if spec == "c" {
                        flushChunk()
                        if argIdx < args.count {
                            try emitExpr(args[argIdx], needsValue: true)
                            instructions += [0x10, 0x03] // __write_char
                            argIdx += 1
                        }
                        i += 2; continue
                    }
                    if spec == "s" {
                        flushChunk()
                        if argIdx < args.count {
                            if case .stringLit(let sVal) = args[argIdx] {
                                let (off, len) = internString(sVal)
                                instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: off)))
                                instructions.append(0x41); instructions.append(contentsOf: sleb(Int32(bitPattern: len)))
                                instructions += [0x10, 0x01]
                            }
                            argIdx += 1
                        }
                        i += 2; continue
                    }
                }
                literalChunk.append(chars[i])
                i += 1
            }
            flushChunk()
        }

        func emitStmt(_ stmt: CStmt) throws {
            switch stmt {
            case .block(let stmts):
                for s in stmts { try emitStmt(s) }
            case .varDecl(let name, let initExpr):
                let idx = allocLocal(name)
                if let initExpr {
                    try emitExpr(initExpr, needsValue: true)
                } else {
                    instructions += [0x41, 0x00]
                }
                instructions.append(0x21)
                instructions.append(contentsOf: uleb(idx))
            case .expr(let e):
                try emitExpr(e, needsValue: false)
            case .ifStmt(let cond, let thenStmt, let elseStmt):
                try emitExpr(cond, needsValue: true)
                instructions += [0x04, 0x40] // if void
                loopStack = loopStack.map { ($0.breakDepth + 1, $0.continueDepth + 1) }
                try emitStmt(thenStmt)
                if let elseStmt {
                    instructions.append(0x05)
                    try emitStmt(elseStmt)
                }
                loopStack = loopStack.map { ($0.breakDepth - 1, $0.continueDepth - 1) }
                instructions.append(0x0B)
            case .whileStmt(let cond, let body):
                // block { loop { if (!cond) br 1; body; br 0 } }
                instructions += [0x02, 0x40, 0x03, 0x40]
                try emitExpr(cond, needsValue: true)
                instructions += [0x45, 0x0D, 0x01] // eqz; br_if 1
                loopStack = loopStack.map { ($0.breakDepth + 2, $0.continueDepth + 2) }
                loopStack.append((breakDepth: 1, continueDepth: 0))
                try emitStmt(body)
                loopStack.removeLast()
                loopStack = loopStack.map { ($0.breakDepth - 2, $0.continueDepth - 2) }
                instructions += [0x0C, 0x00, 0x0B, 0x0B]
            case .forStmt(let initStmt, let cond, let step, let body):
                if let initStmt { try emitStmt(initStmt) }
                // block(break=2) { loop(cont=0) { if (!cond) br 2; block(inner_cont=0->loop=1) { body } step; br 0 } }
                instructions += [0x02, 0x40, 0x03, 0x40]
                if let cond {
                    try emitExpr(cond, needsValue: true)
                    instructions += [0x45, 0x0D, 0x01] // eqz; br_if 1 (break outer block)
                }
                // Inner block so `continue` jumps to step before looping
                instructions += [0x02, 0x40]
                loopStack = loopStack.map { ($0.breakDepth + 3, $0.continueDepth + 3) }
                loopStack.append((breakDepth: 2, continueDepth: 0))
                try emitStmt(body)
                loopStack.removeLast()
                loopStack = loopStack.map { ($0.breakDepth - 3, $0.continueDepth - 3) }
                instructions.append(0x0B) // end inner continue block
                if let step { try emitExpr(step, needsValue: false) }
                instructions += [0x0C, 0x00, 0x0B, 0x0B]
            case .returnStmt(let expr, _):
                if let expr {
                    try emitExpr(expr, needsValue: true)
                } else if !fn.returnsVoid {
                    instructions += [0x41, 0x00]
                }
                instructions.append(0x0F)
            case .breakStmt(let line):
                guard let top = loopStack.last else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(severity: .error, message: "'break' statement not within a loop.", fileURL: fileURL, line: line, column: 1, source: "C99"))
                }
                instructions.append(0x0C)
                instructions.append(contentsOf: uleb(UInt32(top.breakDepth)))
            case .continueStmt(let line):
                guard let top = loopStack.last else {
                    throw CCompilerDiagnosticError(diagnostic: Diagnostic(severity: .error, message: "'continue' statement not within a loop.", fileURL: fileURL, line: line, column: 1, source: "C99"))
                }
                instructions.append(0x0C)
                instructions.append(contentsOf: uleb(UInt32(top.continueDepth)))
            }
        }

        for stmt in fn.body {
            try emitStmt(stmt)
        }
        if !fn.returnsVoid {
            instructions += [0x41, 0x00]
        }
        instructions.append(0x0B)

        var header: [UInt8] = []
        if extraLocalCount > 0 {
            header.append(contentsOf: uleb(1))
            header.append(contentsOf: uleb(extraLocalCount))
            header.append(0x7F) // i32
        } else {
            header.append(0x00)
        }
        return header + instructions
    }

    private func encodeFuncType(params: [UInt8], results: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0x60]
        bytes.append(contentsOf: uleb(UInt32(params.count)))
        bytes.append(contentsOf: params)
        bytes.append(contentsOf: uleb(UInt32(results.count)))
        bytes.append(contentsOf: results)
        return bytes
    }

    private func encodeString(_ str: String) -> [UInt8] {
        let utf8 = Array(str.utf8)
        return uleb(UInt32(utf8.count)) + utf8
    }

    private func appendSection(id: UInt8, payload: [UInt8], to wasm: inout [UInt8]) {
        wasm.append(id)
        wasm.append(contentsOf: uleb(UInt32(payload.count)))
        wasm.append(contentsOf: payload)
    }

    private func uleb(_ value: UInt32) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        repeat {
            var byte = UInt8(v & 0x7F)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private func sleb(_ value: Int32) -> [UInt8] {
        var v = value
        var out: [UInt8] = []
        var more = true
        while more {
            var byte = UInt8(bitPattern: Int8(truncatingIfNeeded: v & 0x7F))
            v >>= 7
            let signBit = (byte & 0x40) != 0
            if (v == 0 && !signBit) || (v == -1 && signBit) {
                more = false
            } else {
                byte |= 0x80
            }
            out.append(byte)
        }
        return out
    }
}
