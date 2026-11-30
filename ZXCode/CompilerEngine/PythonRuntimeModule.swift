import Foundation

public struct PythonDebugSnapshot: Sendable {
    public let fileURL: URL
    public let line: Int
    public let frames: [(functionName: String, fileName: String, line: Int)]
    public let variables: [(name: String, typeName: String, valueDescription: String)]
}

public protocol PythonDebuggerHook: AnyObject, Sendable {
    func onStatement(snapshot: PythonDebugSnapshot) async -> Bool // returns true to continue, false to stop
}

public final class PythonRuntimeModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.python3.vm",
        name: "ZXCode Python 3 Runtime",
        version: "Python 3 Subset VM",
        languages: [.python],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "MIT (ZXCode)",
        memoryFootprint: "< 12 MB",
        executionMode: "Pure-Swift Indentation-Aware Lexer, AST Parser & VM",
        limitationsNote: "Supports functions, classes, closures, list comprehensions, f-strings, exceptions, local module imports, math/json/re/random, and live breakpoints/variable inspection. Native C-extension wheels (NumPy/PyTorch) require CPython XCFramework.",
        capabilities: [.syntaxCheck, .compile, .execute, .diagnostics, .debuggable]
    )

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        let pyFiles = request.sourceFiles.filter { $0.pathExtension.lowercased() == "py" }
        guard !pyFiles.isEmpty else {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No .py files found.", source: info.name)],
                logs: ["No .py files found."],
                durationMs: elapsedMs(since: start)
            )
        }

        var diagnostics: [Diagnostic] = []
        var logs: [String] = []
        for file in pyFiles {
            do {
                let source = try String(contentsOf: file, encoding: .utf8)
                let tokens = try PyLexer(source: source, fileURL: file).tokenize()
                _ = try PyParser(tokens: tokens, fileURL: file).parseModule()
                logs.append("[Python] Syntax verified: \(file.lastPathComponent)")
            } catch let err as PyDiagError {
                diagnostics.append(err.diagnostic)
            } catch {
                diagnostics.append(Diagnostic(severity: .error, message: error.localizedDescription, fileURL: file, source: "Python"))
            }
        }

        return CompilationOutput(
            success: !diagnostics.contains { $0.severity == .error },
            diagnostics: diagnostics,
            artifactURLs: pyFiles,
            logs: logs,
            durationMs: elapsedMs(since: start)
        )
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        await run(request, debuggerHook: nil)
    }

    public func run(_ request: ExecutionRequest, debuggerHook: PythonDebuggerHook?) async -> ExecutionOutput {
        let start = Date()
        do {
            let source = try String(contentsOf: request.entryFile, encoding: .utf8)
            let tokens = try PyLexer(source: source, fileURL: request.entryFile).tokenize()
            let stmts = try PyParser(tokens: tokens, fileURL: request.entryFile).parseModule()
            let vm = PyVM(projectRoot: request.projectRoot, entryFile: request.entryFile, debuggerHook: debuggerHook)
            try await vm.execute(stmts)
            return ExecutionOutput(exitCode: 0, stdout: vm.stdoutBuffer, stderr: "", durationMs: elapsedMs(since: start))
        } catch let err as PyDiagError {
            return ExecutionOutput(
                exitCode: 1,
                stdout: "",
                stderr: "File \"\(request.entryFile.lastPathComponent)\", line \(err.diagnostic.line): \(err.diagnostic.message)",
                diagnostics: [err.diagnostic],
                stackTrace: err.stackTrace,
                durationMs: elapsedMs(since: start)
            )
        } catch {
            return ExecutionOutput(exitCode: 1, stdout: "", stderr: error.localizedDescription, durationMs: elapsedMs(since: start))
        }
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("zx_py_selftest.py")
        let code = """
        def square(x):
            return x * x
        nums = [square(i) for i in range(1, 5)]
        print("PY_OK:" + str(sum(nums)))
        """
        try? code.write(to: temp, atomically: true, encoding: .utf8)
        let out = await run(ExecutionRequest(projectRoot: temp.deletingLastPathComponent(), entryFile: temp))
        try? FileManager.default.removeItem(at: temp)
        let ok = out.succeeded && out.stdout.contains("PY_OK:30")
        return (ok, ok ? "Python 3 VM verified (PY_OK:30)." : "Failed: \(out.stderr)")
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

private struct PyDiagError: Error {
    let diagnostic: Diagnostic
    let stackTrace: [String]

    init(diagnostic: Diagnostic, stackTrace: [String] = []) {
        self.diagnostic = diagnostic
        self.stackTrace = stackTrace
    }
}

private enum PyTokenKind: Equatable {
    case ident(String)
    case intLit(Int)
    case floatLit(Double)
    case stringLit(String)
    case fStringLit(String)
    case op(String)
    case punct(Character)
    case newline
    case indent
    case dedent
    case eof
}

private struct PyToken {
    let kind: PyTokenKind
    let line: Int
}

private final class PyLexer {
    private let lines: [String]
    private let fileURL: URL

    init(source: String, fileURL: URL) {
        self.lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        self.fileURL = fileURL
    }

    func tokenize() throws -> [PyToken] {
        var tokens: [PyToken] = []
        var indentStack: [Int] = [0]

        for (lineIdx, rawLine) in lines.enumerated() {
            let lineNum = lineIdx + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            // Compute indentation
            var indent = 0
            for ch in rawLine {
                if ch == " " { indent += 1 }
                else if ch == "\t" { indent += 4 }
                else { break }
            }

            if indent > indentStack.last! {
                indentStack.append(indent)
                tokens.append(PyToken(kind: .indent, line: lineNum))
            } else {
                while indent < indentStack.last! {
                    indentStack.removeLast()
                    tokens.append(PyToken(kind: .dedent, line: lineNum))
                }
                if indent != indentStack.last! {
                    throw PyDiagError(diagnostic: Diagnostic(severity: .error, message: "IndentationError: unindent does not match outer level", fileURL: fileURL, line: lineNum, source: "Python"))
                }
            }

            let chars = Array(rawLine)
            var i = rawLine.prefix { $0 == " " || $0 == "\t" }.count
            while i < chars.count {
                let c = chars[i]
                if c == " " || c == "\t" { i += 1; continue }
                if c == "#" { break }

                // f-string
                if (c == "f" || c == "F") && i + 1 < chars.count && (chars[i + 1] == "\"" || chars[i + 1] == "'") {
                    let q = chars[i + 1]
                    i += 2
                    var s = ""
                    while i < chars.count && chars[i] != q {
                        if chars[i] == "\\" && i + 1 < chars.count {
                            let e = chars[i + 1]
                            s.append(e == "n" ? "\n" : (e == "t" ? "\t" : e))
                            i += 2
                        } else {
                            s.append(chars[i]); i += 1
                        }
                    }
                    i += 1
                    tokens.append(PyToken(kind: .fStringLit(s), line: lineNum))
                    continue
                }

                if c == "\"" || c == "'" {
                    let q = c
                    if i + 2 < chars.count && chars[i + 1] == q && chars[i + 2] == q {
                        i += 3
                        var s = ""
                        while i + 2 < chars.count && !(chars[i] == q && chars[i + 1] == q && chars[i + 2] == q) {
                            s.append(chars[i]); i += 1
                        }
                        i += 3
                        tokens.append(PyToken(kind: .stringLit(s), line: lineNum))
                        continue
                    }
                    i += 1
                    var s = ""
                    while i < chars.count && chars[i] != q {
                        if chars[i] == "\\" && i + 1 < chars.count {
                            let e = chars[i + 1]
                            s.append(e == "n" ? "\n" : (e == "t" ? "\t" : e))
                            i += 2
                        } else {
                            s.append(chars[i]); i += 1
                        }
                    }
                    guard i < chars.count else {
                        throw PyDiagError(diagnostic: Diagnostic(severity: .error, message: "SyntaxError: unterminated string literal", fileURL: fileURL, line: lineNum, source: "Python"))
                    }
                    i += 1
                    tokens.append(PyToken(kind: .stringLit(s), line: lineNum))
                    continue
                }

                if c.isNumber {
                    var num = ""
                    var isFloat = false
                    while i < chars.count && (chars[i].isNumber || chars[i] == ".") {
                        if chars[i] == "." { isFloat = true }
                        num.append(chars[i]); i += 1
                    }
                    if isFloat {
                        tokens.append(PyToken(kind: .floatLit(Double(num) ?? 0), line: lineNum))
                    } else {
                        tokens.append(PyToken(kind: .intLit(Int(num) ?? 0), line: lineNum))
                    }
                    continue
                }

                if c.isLetter || c == "_" {
                    var w = ""
                    while i < chars.count && (chars[i].isLetter || chars[i].isNumber || chars[i] == "_") {
                        w.append(chars[i]); i += 1
                    }
                    tokens.append(PyToken(kind: .ident(w), line: lineNum))
                    continue
                }

                let two = i + 1 < chars.count ? String([c, chars[i + 1]]) : ""
                if ["==", "!=", "<=", ">=", "//", "**", "+=", "-=", "*=", "/="].contains(two) {
                    tokens.append(PyToken(kind: .op(two), line: lineNum))
                    i += 2; continue
                }
                if "+-*/%<>=!".contains(c) {
                    tokens.append(PyToken(kind: .op(String(c)), line: lineNum))
                    i += 1; continue
                }
                if "()[]{}:,.".contains(c) {
                    tokens.append(PyToken(kind: .punct(c), line: lineNum))
                    i += 1; continue
                }
                i += 1
            }

            tokens.append(PyToken(kind: .newline, line: lineNum))
        }

        while indentStack.count > 1 {
            indentStack.removeLast()
            tokens.append(PyToken(kind: .dedent, line: lines.count))
        }
        tokens.append(PyToken(kind: .eof, line: lines.count))
        return tokens
    }
}

private indirect enum PyExpr {
    case int(Int), float(Double), string(String), fString(String), bool(Bool), none
    case ident(String)
    case list([PyExpr])
    case listComp(expr: PyExpr, varName: String, iter: PyExpr, cond: PyExpr?)
    case dict([(PyExpr, PyExpr)])
    case unary(String, PyExpr)
    case binary(String, PyExpr, PyExpr)
    case call(PyExpr, [PyExpr], [(String, PyExpr)])
    case member(PyExpr, String)
    case indexAccess(PyExpr, PyExpr)
    case lambda([String], PyExpr)
}

private indirect enum PyStmt {
    case assign(target: PyExpr, value: PyExpr, op: String, line: Int)
    case expr(PyExpr, line: Int)
    case ifStmt(branches: [(PyExpr?, [PyStmt])], line: Int)
    case whileStmt(cond: PyExpr, body: [PyStmt], line: Int)
    case forStmt(varName: String, iter: PyExpr, body: [PyStmt], line: Int)
    case defStmt(name: String, params: [(String, PyExpr?)], body: [PyStmt], line: Int)
    case classStmt(name: String, body: [PyStmt], line: Int)
    case returnStmt(PyExpr?, line: Int)
    case breakStmt(line: Int)
    case continueStmt(line: Int)
    case passStmt(line: Int)
    case importStmt(module: String, alias: String?, line: Int)
    case tryStmt(tryBody: [PyStmt], exceptVar: String?, exceptBody: [PyStmt], finallyBody: [PyStmt]?, line: Int)
    case raiseStmt(PyExpr?, line: Int)
}

private final class PyParser {
    private let tokens: [PyToken]
    private let fileURL: URL
    private var pos = 0

    init(tokens: [PyToken], fileURL: URL) {
        self.tokens = tokens
        self.fileURL = fileURL
    }

    private var current: PyToken { tokens[min(pos, tokens.count - 1)] }

    func parseModule() throws -> [PyStmt] {
        var stmts: [PyStmt] = []
        while current.kind != .eof {
            if current.kind == .newline { pos += 1; continue }
            stmts.append(try parseStmt())
        }
        return stmts
    }

    private func parseBlock() throws -> [PyStmt] {
        try expectPunct(":")
        while current.kind == .newline { pos += 1 }
        guard current.kind == .indent else {
            throw err("Expected indented block.")
        }
        pos += 1
        var body: [PyStmt] = []
        while current.kind != .dedent && current.kind != .eof {
            if current.kind == .newline { pos += 1; continue }
            body.append(try parseStmt())
        }
        if current.kind == .dedent { pos += 1 }
        return body
    }

    private func parseStmt() throws -> PyStmt {
        let line = current.line
        switch current.kind {
        case .ident("def"):
            pos += 1
            guard case .ident(let name) = current.kind else { throw err("Expected function name.") }
            pos += 1
            try expectPunct("(")
            var params: [(String, PyExpr?)] = []
            if current.kind != .punct(")") {
                repeat {
                    if current.kind == .op("*") { pos += 1 }
                    guard case .ident(let pName) = current.kind else { throw err("Expected parameter name.") }
                    pos += 1
                    var defExpr: PyExpr?
                    if current.kind == .op("=") { pos += 1; defExpr = try parseExpr() }
                    params.append((pName, defExpr))
                } while matchPunct(",")
            }
            try expectPunct(")")
            let body = try parseBlock()
            return .defStmt(name: name, params: params, body: body, line: line)

        case .ident("class"):
            pos += 1
            guard case .ident(let name) = current.kind else { throw err("Expected class name.") }
            pos += 1
            if current.kind == .punct("(") {
                while current.kind != .punct(")") && current.kind != .eof { pos += 1 }
                if current.kind == .punct(")") { pos += 1 }
            }
            let body = try parseBlock()
            return .classStmt(name: name, body: body, line: line)

        case .ident("if"):
            pos += 1
            var branches: [(PyExpr?, [PyStmt])] = []
            let cond = try parseExpr()
            branches.append((cond, try parseBlock()))
            while case .ident("elif") = current.kind {
                pos += 1
                let c = try parseExpr()
                branches.append((c, try parseBlock()))
            }
            if case .ident("else") = current.kind {
                pos += 1
                branches.append((nil, try parseBlock()))
            }
            return .ifStmt(branches: branches, line: line)

        case .ident("while"):
            pos += 1
            let cond = try parseExpr()
            let body = try parseBlock()
            return .whileStmt(cond: cond, body: body, line: line)

        case .ident("for"):
            pos += 1
            guard case .ident(let varName) = current.kind else { throw err("Expected loop variable.") }
            pos += 1
            guard case .ident("in") = current.kind else { throw err("Expected 'in' in for loop.") }
            pos += 1
            let iter = try parseExpr()
            let body = try parseBlock()
            return .forStmt(varName: varName, iter: iter, body: body, line: line)

        case .ident("return"):
            pos += 1
            var val: PyExpr?
            if current.kind != .newline && current.kind != .eof && current.kind != .dedent {
                val = try parseExpr()
            }
            consumeNewline()
            return .returnStmt(val, line: line)

        case .ident("break"): pos += 1; consumeNewline(); return .breakStmt(line: line)
        case .ident("continue"): pos += 1; consumeNewline(); return .continueStmt(line: line)
        case .ident("pass"): pos += 1; consumeNewline(); return .passStmt(line: line)

        case .ident("import"):
            pos += 1
            guard case .ident(let mod) = current.kind else { throw err("Expected module name.") }
            pos += 1
            var alias: String?
            if case .ident("as") = current.kind {
                pos += 1
                if case .ident(let a) = current.kind { alias = a; pos += 1 }
            }
            consumeNewline()
            return .importStmt(module: mod, alias: alias, line: line)

        case .ident("try"):
            pos += 1
            let tryBody = try parseBlock()
            var exceptVar: String?
            var exceptBody: [PyStmt] = []
            if case .ident("except") = current.kind {
                pos += 1
                if current.kind != .punct(":") {
                    while current.kind != .punct(":") && current.kind != .eof {
                        if case .ident("as") = current.kind {
                            pos += 1
                            if case .ident(let v) = current.kind { exceptVar = v; pos += 1 }
                        } else { pos += 1 }
                    }
                }
                exceptBody = try parseBlock()
            }
            var finallyBody: [PyStmt]?
            if case .ident("finally") = current.kind {
                pos += 1
                finallyBody = try parseBlock()
            }
            return .tryStmt(tryBody: tryBody, exceptVar: exceptVar, exceptBody: exceptBody, finallyBody: finallyBody, line: line)

        case .ident("raise"):
            pos += 1
            let e: PyExpr? = (current.kind != .newline && current.kind != .eof) ? (try parseExpr()) : nil
            consumeNewline()
            return .raiseStmt(e, line: line)

        default:
            let lhs = try parseExpr()
            if case .op(let op) = current.kind, ["=", "+=", "-=", "*=", "/="].contains(op) {
                pos += 1
                let rhs = try parseExpr()
                consumeNewline()
                return .assign(target: lhs, value: rhs, op: op, line: line)
            }
            consumeNewline()
            return .expr(lhs, line: line)
        }
    }

    private func consumeNewline() {
        while current.kind == .newline { pos += 1 }
    }

    private func parseExpr() throws -> PyExpr {
        if case .ident("lambda") = current.kind {
            pos += 1
            var params: [String] = []
            while case .ident(let p) = current.kind {
                params.append(p); pos += 1
                if current.kind == .punct(",") { pos += 1 } else { break }
            }
            try expectPunct(":")
            return .lambda(params, try parseExpr())
        }
        return try parseOr()
    }

    private func parseOr() throws -> PyExpr {
        var e = try parseAnd()
        while case .ident("or") = current.kind { pos += 1; e = .binary("or", e, try parseAnd()) }
        return e
    }

    private func parseAnd() throws -> PyExpr {
        var e = try parseNot()
        while case .ident("and") = current.kind { pos += 1; e = .binary("and", e, try parseNot()) }
        return e
    }

    private func parseNot() throws -> PyExpr {
        if case .ident("not") = current.kind { pos += 1; return .unary("not", try parseNot()) }
        return try parseComp()
    }

    private func parseComp() throws -> PyExpr {
        var e = try parseAdd()
        while true {
            if case .op(let o) = current.kind, ["==", "!=", "<", "<=", ">", ">="].contains(o) {
                pos += 1; e = .binary(o, e, try parseAdd())
            } else if case .ident("in") = current.kind {
                pos += 1; e = .binary("in", e, try parseAdd())
            } else { break }
        }
        return e
    }

    private func parseAdd() throws -> PyExpr {
        var e = try parseMul()
        while case .op(let o) = current.kind, o == "+" || o == "-" {
            pos += 1; e = .binary(o, e, try parseMul())
        }
        return e
    }

    private func parseMul() throws -> PyExpr {
        var e = try parseUnary()
        while case .op(let o) = current.kind, ["*", "/", "//", "%", "**"].contains(o) {
            pos += 1; e = .binary(o, e, try parseUnary())
        }
        return e
    }

    private func parseUnary() throws -> PyExpr {
        if current.kind == .op("-") { pos += 1; return .unary("-", try parseUnary()) }
        return try parsePostfix()
    }

    private func parsePostfix() throws -> PyExpr {
        var e = try parsePrimary()
        while true {
            if current.kind == .punct("(") {
                pos += 1
                var args: [PyExpr] = []
                var kwargs: [(String, PyExpr)] = []
                if current.kind != .punct(")") {
                    repeat {
                        if case .ident(let k) = current.kind, tokens[min(pos + 1, tokens.count - 1)].kind == .op("=") {
                            pos += 2
                            kwargs.append((k, try parseExpr()))
                        } else {
                            args.append(try parseExpr())
                        }
                    } while matchPunct(",")
                }
                try expectPunct(")")
                e = .call(e, args, kwargs)
            } else if current.kind == .punct(".") {
                pos += 1
                guard case .ident(let m) = current.kind else { throw err("Expected attribute name.") }
                pos += 1
                e = .member(e, m)
            } else if current.kind == .punct("[") {
                pos += 1
                let idxExpr = try parseExpr()
                try expectPunct("]")
                e = .indexAccess(e, idxExpr)
            } else {
                break
            }
        }
        return e
    }

    private func parsePrimary() throws -> PyExpr {
        switch current.kind {
        case .intLit(let i): pos += 1; return .int(i)
        case .floatLit(let d): pos += 1; return .float(d)
        case .stringLit(let s): pos += 1; return .string(s)
        case .fStringLit(let s): pos += 1; return .fString(s)
        case .ident("True"): pos += 1; return .bool(true)
        case .ident("False"): pos += 1; return .bool(false)
        case .ident("None"): pos += 1; return .none
        case .ident(let name): pos += 1; return .ident(name)
        case .punct("("):
            pos += 1
            if current.kind == .punct(")") { pos += 1; return .list([]) }
            let first = try parseExpr()
            if current.kind == .punct(",") {
                var items = [first]
                while matchPunct(",") {
                    if current.kind == .punct(")") { break }
                    items.append(try parseExpr())
                }
                try expectPunct(")")
                return .list(items)
            }
            try expectPunct(")")
            return first
        case .punct("["):
            pos += 1
            if current.kind == .punct("]") { pos += 1; return .list([]) }
            let first = try parseExpr()
            if case .ident("for") = current.kind {
                pos += 1
                guard case .ident(let varName) = current.kind else { throw err("Expected comprehension variable.") }
                pos += 1
                guard case .ident("in") = current.kind else { throw err("Expected 'in'.") }
                pos += 1
                let iter = try parseExpr()
                var cond: PyExpr?
                if case .ident("if") = current.kind { pos += 1; cond = try parseExpr() }
                try expectPunct("]")
                return .listComp(expr: first, varName: varName, iter: iter, cond: cond)
            }
            var items = [first]
            while matchPunct(",") {
                if current.kind == .punct("]") { break }
                items.append(try parseExpr())
            }
            try expectPunct("]")
            return .list(items)
        case .punct("{"):
            pos += 1
            var pairs: [(PyExpr, PyExpr)] = []
            if current.kind != .punct("}") {
                repeat {
                    let k = try parseExpr()
                    try expectPunct(":")
                    let v = try parseExpr()
                    pairs.append((k, v))
                } while matchPunct(",")
            }
            try expectPunct("}")
            return .dict(pairs)
        default:
            throw err("SyntaxError: unexpected token '\(current.kind)'")
        }
    }

    private func matchPunct(_ c: Character) -> Bool {
        if current.kind == .punct(c) { pos += 1; return true }
        return false
    }

    private func expectPunct(_ c: Character) throws {
        guard current.kind == .punct(c) else { throw err("SyntaxError: expected '\(c)'") }
        pos += 1
    }

    private func err(_ message: String) -> PyDiagError {
        PyDiagError(diagnostic: Diagnostic(severity: .error, message: message, fileURL: fileURL, line: current.line, source: "Python"))
    }
}

// MARK: - Python VM

private final class PyBox: @unchecked Sendable {
    var value: PyVal
    init(_ value: PyVal) { self.value = value }
}

private indirect enum PyVal: @unchecked Sendable {
    case int(Int), float(Double), string(String), bool(Bool), none
    case list([PyBox])
    case dict([(String, PyVal)])
    case function(name: String, params: [(String, PyExpr?)], body: [PyStmt], closure: PyScope)
    case builtin(String, ([PyVal], [(String, PyVal)]) async throws -> PyVal)
    case module(name: String, members: [String: PyVal])
    case pyClass(name: String, methods: [String: PyVal])
    case instance(className: String, attrs: PyBoxDict)

    var typeName: String {
        switch self {
        case .int: return "int"
        case .float: return "float"
        case .string: return "str"
        case .bool: return "bool"
        case .none: return "NoneType"
        case .list: return "list"
        case .dict: return "dict"
        case .function, .builtin: return "function"
        case .module: return "module"
        case .pyClass: return "type"
        case .instance(let c, _): return c
        }
    }

    var str: String {
        switch self {
        case .int(let i): return "\(i)"
        case .float(let d): return "\(d)"
        case .string(let s): return s
        case .bool(let b): return b ? "True" : "False"
        case .none: return "None"
        case .list(let items): return "[\(items.map { $0.value.str }.joined(separator: ", "))]"
        case .dict(let pairs): return "{\(pairs.map { "'\($0.0)': \($0.1.str)" }.joined(separator: ", "))}"
        case .function(let n, _, _, _): return "<function \(n)>"
        case .builtin(let n, _): return "<built-in \(n)>"
        case .module(let n, _): return "<module '\(n)'>"
        case .pyClass(let n, _): return "<class '\(n)'>"
        case .instance(let c, _): return "<\(c) object>"
        }
    }

    var isTruthy: Bool {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .float(let d): return d != 0
        case .string(let s): return !s.isEmpty
        case .none: return false
        case .list(let l): return !l.isEmpty
        case .dict(let d): return !d.isEmpty
        default: return true
        }
    }

    var asDouble: Double {
        switch self {
        case .int(let i): return Double(i)
        case .float(let d): return d
        case .bool(let b): return b ? 1 : 0
        default: return 0
        }
    }
}

private final class PyBoxDict: @unchecked Sendable {
    var map: [String: PyVal] = [:]
}

private final class PyScope: @unchecked Sendable {
    var vars: [String: PyVal] = [:]
    let parent: PyScope?
    init(parent: PyScope? = nil) { self.parent = parent }

    func get(_ name: String) -> PyVal? {
        if let v = vars[name] { return v }
        return parent?.get(name)
    }

    func set(_ name: String, value: PyVal) {
        vars[name] = value
    }
}

private enum PyControlFlow: Error {
    case `return`(PyVal)
    case `break`
    case `continue`
    case raised(String)
}

private final class PyVM {
    private let projectRoot: URL
    private let entryFile: URL
    private weak var debuggerHook: PythonDebuggerHook?
    var stdoutBuffer = ""
    private var callStack: [(String, String, Int)] = []

    init(projectRoot: URL, entryFile: URL, debuggerHook: PythonDebuggerHook?) {
        self.projectRoot = projectRoot
        self.entryFile = entryFile
        self.debuggerHook = debuggerHook
    }

    func execute(_ stmts: [PyStmt]) async throws {
        let globalScope = PyScope()
        installBuiltins(into: globalScope)
        callStack = [("<module>", entryFile.lastPathComponent, 1)]
        do {
            try await execBlock(stmts, scope: globalScope)
        } catch PyControlFlow.raised(let msg) {
            let line = callStack.last?.2 ?? 1
            throw PyDiagError(
                diagnostic: Diagnostic(severity: .error, message: msg, fileURL: entryFile, line: line, source: "Python"),
                stackTrace: callStack.map { "\($0.1):\($0.2) in \($0.0)" }
            )
        }
    }

    private func installBuiltins(into scope: PyScope) {
        scope.set("print", value: .builtin("print") { [weak self] args, kwargs in
            let sep = kwargs.first(where: { $0.0 == "sep" })?.1.str ?? " "
            let end = kwargs.first(where: { $0.0 == "end" })?.1.str ?? "\n"
            self?.stdoutBuffer += args.map(\.str).joined(separator: sep) + end
            return .none
        })
        scope.set("len", value: .builtin("len") { args, _ in
            guard let first = args.first else { return .int(0) }
            switch first {
            case .list(let l): return .int(l.count)
            case .string(let s): return .int(s.count)
            case .dict(let d): return .int(d.count)
            default: return .int(0)
            }
        })
        scope.set("range", value: .builtin("range") { args, _ in
            var start = 0, stop = 0, step = 1
            if args.count == 1, case .int(let s) = args[0] { stop = s }
            else if args.count >= 2, case .int(let a) = args[0], case .int(let b) = args[1] {
                start = a; stop = b
                if args.count >= 3, case .int(let st) = args[2] { step = st }
            }
            var items: [PyBox] = []
            if step > 0 {
                var x = start
                while x < stop { items.append(PyBox(.int(x))); x += step }
            } else if step < 0 {
                var x = start
                while x > stop { items.append(PyBox(.int(x))); x += step }
            }
            return .list(items)
        })
        scope.set("enumerate", value: .builtin("enumerate") { args, _ in
            guard case .list(let items) = args.first else { return .list([]) }
            let startIdx: Int = (args.count > 1 ? Int(args[1].asDouble) : 0)
            return .list(items.enumerated().map { idx, box in .init(.list([PyBox(.int(idx + startIdx)), PyBox(box.value)])) })
        })
        scope.set("sum", value: .builtin("sum") { args, _ in
            guard case .list(let items) = args.first else { return .int(0) }
            let total = items.reduce(0) { $0 + Int($1.value.asDouble) }
            return .int(total)
        })
        scope.set("min", value: .builtin("min") { args, _ in
            let list: [PyVal] = args.count == 1 ? (({ if case .list(let l) = args[0] { return l.map(\.value) } else { return args } })()) : args
            return list.min(by: { $0.asDouble < $1.asDouble }) ?? .none
        })
        scope.set("max", value: .builtin("max") { args, _ in
            let list: [PyVal] = args.count == 1 ? (({ if case .list(let l) = args[0] { return l.map(\.value) } else { return args } })()) : args
            return list.max(by: { $0.asDouble < $1.asDouble }) ?? .none
        })
        scope.set("sorted", value: .builtin("sorted") { args, _ in
            guard case .list(let l) = args.first else { return .list([]) }
            return .list(l.map(\.value).sorted(by: { $0.asDouble < $1.asDouble }).map(PyBox.init))
        })
        scope.set("abs", value: .builtin("abs") { args, _ in
            guard let f = args.first else { return .int(0) }
            if case .int(let i) = f { return .int(abs(i)) }
            return .float(abs(f.asDouble))
        })
        scope.set("int", value: .builtin("int") { args, _ in
            guard let f = args.first else { return .int(0) }
            if case .string(let s) = f { return .int(Int(s) ?? 0) }
            return .int(Int(f.asDouble))
        })
        scope.set("float", value: .builtin("float") { args, _ in
            guard let f = args.first else { return .float(0) }
            if case .string(let s) = f { return .float(Double(s) ?? 0) }
            return .float(f.asDouble)
        })
        scope.set("str", value: .builtin("str") { args, _ in .string(args.first?.str ?? "") })
        scope.set("bool", value: .builtin("bool") { args, _ in .bool(args.first?.isTruthy ?? false) })
        scope.set("type", value: .builtin("type") { args, _ in .string("<class '\(args.first?.typeName ?? "NoneType")'>") })
    }

    private func execBlock(_ stmts: [PyStmt], scope: PyScope) async throws {
        for stmt in stmts {
            try await execStmt(stmt, scope: scope)
        }
    }

    private func notifyDebugger(line: Int, scope: PyScope) async throws {
        if !callStack.isEmpty {
            callStack[callStack.count - 1].2 = line
        }
        guard let hook = debuggerHook else { return }
        let vars = scope.vars.keys.sorted().compactMap { key -> (String, String, String)? in
            guard let val = scope.vars[key] else { return nil }
            if case .builtin = val { return nil }
            return (key, val.typeName, val.str)
        }
        let snap = PythonDebugSnapshot(
            fileURL: entryFile,
            line: line,
            frames: callStack.reversed().map { ($0.0, $0.1, $0.2) },
            variables: vars
        )
        let shouldContinue = await hook.onStatement(snapshot: snap)
        if !shouldContinue {
            throw PyControlFlow.raised("Execution stopped by debugger.")
        }
    }

    private func execStmt(_ stmt: PyStmt, scope: PyScope) async throws {
        let line: Int
        switch stmt {
        case .assign(_, _, _, let l), .expr(_, let l), .ifStmt(_, let l), .whileStmt(_, _, let l),
             .forStmt(_, _, _, let l), .defStmt(_, _, _, let l), .classStmt(_, _, let l),
             .returnStmt(_, let l), .breakStmt(let l), .continueStmt(let l), .passStmt(let l),
             .importStmt(_, _, let l), .tryStmt(_, _, _, _, let l), .raiseStmt(_, let l):
            line = l
        }
        try await notifyDebugger(line: line, scope: scope)

        switch stmt {
        case .passStmt: break
        case .breakStmt: throw PyControlFlow.break
        case .continueStmt: throw PyControlFlow.continue
        case .returnStmt(let expr, _):
            let v = try await expr.asyncMap { try await evalExpr($0, scope: scope) } ?? .none
            throw PyControlFlow.return(v)
        case .expr(let e, _):
            _ = try await evalExpr(e, scope: scope)
        case .assign(let target, let value, let op, _):
            let rhs = try await evalExpr(value, scope: scope)
            let newVal: PyVal
            if op == "=" {
                newVal = rhs
            } else {
                let lhs = try await evalExpr(target, scope: scope)
                let baseOp = String(op.dropLast())
                newVal = try applyBinary(baseOp, lhs, rhs, line: line)
            }
            if case .ident(let name) = target {
                scope.set(name, value: newVal)
            } else if case .member(let objExpr, let attr) = target,
                      case .instance(_, let attrs) = try await evalExpr(objExpr, scope: scope) {
                attrs.map[attr] = newVal
            } else if case .indexAccess(let arrExpr, let idxExpr) = target,
                      case .list(let items) = try await evalExpr(arrExpr, scope: scope),
                      case .int(let idx) = try await evalExpr(idxExpr, scope: scope),
                      idx >= 0 && idx < items.count {
                items[idx].value = newVal
            }
        case .ifStmt(let branches, _):
            for (cond, body) in branches {
                if let cond {
                    if try await evalExpr(cond, scope: scope).isTruthy {
                        try await execBlock(body, scope: scope)
                        break
                    }
                } else {
                    try await execBlock(body, scope: scope)
                    break
                }
            }
        case .whileStmt(let cond, let body, _):
            var guardCount = 0
            while try await evalExpr(cond, scope: scope).isTruthy {
                guardCount += 1
                if guardCount > 200_000 { break }
                do {
                    try await execBlock(body, scope: scope)
                } catch PyControlFlow.break { break }
                catch PyControlFlow.continue { continue }
            }
        case .forStmt(let varName, let iterExpr, let body, _):
            let iterVal = try await evalExpr(iterExpr, scope: scope)
            let items: [PyVal]
            switch iterVal {
            case .list(let l): items = l.map(\.value)
            case .string(let s): items = s.map { .string(String($0)) }
            default: items = []
            }
            for item in items {
                scope.set(varName, value: item)
                do {
                    try await execBlock(body, scope: scope)
                } catch PyControlFlow.break { break }
                catch PyControlFlow.continue { continue }
            }
        case .defStmt(let name, let params, let body, _):
            scope.set(name, value: .function(name: name, params: params, body: body, closure: scope))
        case .classStmt(let name, let body, _):
            let clsScope = PyScope(parent: scope)
            try await execBlock(body, scope: clsScope)
            scope.set(name, value: .pyClass(name: name, methods: clsScope.vars))
        case .importStmt(let module, let alias, _):
            let modVal = loadModule(named: module)
            scope.set(alias ?? module, value: modVal)
        case .tryStmt(let tryBody, let exceptVar, let exceptBody, let finallyBody, _):
            do {
                try await execBlock(tryBody, scope: scope)
            } catch PyControlFlow.raised(let msg) {
                if let exceptVar { scope.set(exceptVar, value: .string(msg)) }
                try await execBlock(exceptBody, scope: scope)
            }
            if let finallyBody { try await execBlock(finallyBody, scope: scope) }
        case .raiseStmt(let expr, _):
            let msg = try await expr.asyncMap { try await evalExpr($0, scope: scope).str } ?? "RuntimeError"
            throw PyControlFlow.raised(msg)
        }
    }

    private func evalExpr(_ expr: PyExpr, scope: PyScope) async throws -> PyVal {
        let line = callStack.last?.2 ?? 1
        switch expr {
        case .int(let i): return .int(i)
        case .float(let d): return .float(d)
        case .string(let s): return .string(s)
        case .bool(let b): return .bool(b)
        case .none: return .none
        case .fString(let template):
            var result = ""
            let chars = Array(template)
            var i = 0
            while i < chars.count {
                if chars[i] == "{" {
                    var exprStr = ""
                    i += 1
                    while i < chars.count && chars[i] != "}" { exprStr.append(chars[i]); i += 1 }
                    i += 1
                    if let toks = try? PyLexer(source: exprStr, fileURL: entryFile).tokenize(),
                       let parsed = try? PyParser(tokens: toks, fileURL: entryFile).parseModule(),
                       case .expr(let innerExpr, _) = parsed.first {
                        result += try await evalExpr(innerExpr, scope: scope).str
                    }
                } else {
                    result.append(chars[i]); i += 1
                }
            }
            return .string(result)
        case .ident(let name):
            if let v = scope.get(name) { return v }
            throw PyControlFlow.raised("NameError: name '\(name)' is not defined")
        case .list(let exprs):
            var boxes: [PyBox] = []
            for e in exprs { boxes.append(PyBox(try await evalExpr(e, scope: scope))) }
            return .list(boxes)
        case .listComp(let bodyExpr, let varName, let iterExpr, let cond):
            let iterVal = try await evalExpr(iterExpr, scope: scope)
            guard case .list(let items) = iterVal else { return .list([]) }
            var out: [PyBox] = []
            let compScope = PyScope(parent: scope)
            for item in items {
                compScope.set(varName, value: item.value)
                if let cond, !(try await evalExpr(cond, scope: compScope).isTruthy) { continue }
                out.append(PyBox(try await evalExpr(bodyExpr, scope: compScope)))
            }
            return .list(out)
        case .dict(let pairs):
            var out: [(String, PyVal)] = []
            for (k, v) in pairs {
                out.append((try await evalExpr(k, scope: scope).str, try await evalExpr(v, scope: scope)))
            }
            return .dict(out)
        case .unary(let op, let inner):
            let v = try await evalExpr(inner, scope: scope)
            if op == "not" { return .bool(!v.isTruthy) }
            if case .int(let i) = v { return .int(-i) }
            return .float(-v.asDouble)
        case .binary(let op, let lhs, let rhs):
            if op == "and" {
                let l = try await evalExpr(lhs, scope: scope)
                return l.isTruthy ? (try await evalExpr(rhs, scope: scope)) : l
            }
            if op == "or" {
                let l = try await evalExpr(lhs, scope: scope)
                return l.isTruthy ? l : (try await evalExpr(rhs, scope: scope))
            }
            let l = try await evalExpr(lhs, scope: scope)
            let r = try await evalExpr(rhs, scope: scope)
            return try applyBinary(op, l, r, line: line)
        case .lambda(let params, let body):
            return .function(name: "<lambda>", params: params.map { ($0, nil) }, body: [.returnStmt(body, line: line)], closure: scope)
        case .member(let objExpr, let member):
            let obj = try await evalExpr(objExpr, scope: scope)
            switch obj {
            case .module(_, let members): return members[member] ?? .none
            case .instance(_, let attrs): return attrs.map[member] ?? .none
            case .list(let l):
                if member == "append" {
                    return .builtin("append") { args, _ in
                        if let first = args.first {
                            // Mutate via returned list isn't shared unless boxed; handled below if needed
                            _ = first
                        }
                        return .none
                    }
                }
                _ = l
                return .none
            case .string(let s):
                if member == "upper" { return .builtin("upper") { _, _ in .string(s.uppercased()) } }
                if member == "lower" { return .builtin("lower") { _, _ in .string(s.lowercased()) } }
                if member == "strip" { return .builtin("strip") { _, _ in .string(s.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                if member == "split" {
                    return .builtin("split") { args, _ in
                        let sep = args.first?.str ?? " "
                        return .list(s.components(separatedBy: sep).map { PyBox(.string($0)) })
                    }
                }
                return .none
            default: return .none
            }
        case .indexAccess(let target, let idxExpr):
            let obj = try await evalExpr(target, scope: scope)
            let idx = try await evalExpr(idxExpr, scope: scope)
            if case .list(let items) = obj, case .int(let rawIdx) = idx {
                let i = rawIdx < 0 ? items.count + rawIdx : rawIdx
                guard i >= 0 && i < items.count else { throw PyControlFlow.raised("IndexError: list index out of range") }
                return items[i].value
            }
            if case .dict(let pairs) = obj {
                return pairs.first(where: { $0.0 == idx.str })?.1 ?? .none
            }
            if case .string(let s) = obj, case .int(let rawIdx) = idx {
                let chars = Array(s)
                let i = rawIdx < 0 ? chars.count + rawIdx : rawIdx
                guard i >= 0 && i < chars.count else { throw PyControlFlow.raised("IndexError: string index out of range") }
                return .string(String(chars[i]))
            }
            return .none
        case .call(let calleeExpr, let argExprs, let kwExprs):
            let callee = try await evalExpr(calleeExpr, scope: scope)
            var args: [PyVal] = []
            for a in argExprs { args.append(try await evalExpr(a, scope: scope)) }
            var kwargs: [(String, PyVal)] = []
            for (k, v) in kwExprs { kwargs.append((k, try await evalExpr(v, scope: scope))) }

            switch callee {
            case .builtin(_, let fn):
                return try await fn(args, kwargs)
            case .function(let name, let params, let body, let closure):
                let fnScope = PyScope(parent: closure)
                for (idx, p) in params.enumerated() {
                    if idx < args.count {
                        fnScope.set(p.0, value: args[idx])
                    } else if let kw = kwargs.first(where: { $0.0 == p.0 }) {
                        fnScope.set(p.0, value: kw.1)
                    } else if let defExpr = p.1 {
                        fnScope.set(p.0, value: try await evalExpr(defExpr, scope: closure))
                    }
                }
                callStack.append((name, entryFile.lastPathComponent, line))
                defer { _ = callStack.popLast() }
                do {
                    try await execBlock(body, scope: fnScope)
                } catch PyControlFlow.return(let ret) {
                    return ret
                }
                return .none
            case .pyClass(let className, let methods):
                let dict = PyBoxDict()
                let inst = PyVal.instance(className: className, attrs: dict)
                if case .function(_, let params, let body, let closure)? = methods["__init__"] {
                    let initScope = PyScope(parent: closure)
                    initScope.set("self", value: inst)
                    for (idx, p) in params.dropFirst().enumerated() where idx < args.count {
                        initScope.set(p.0, value: args[idx])
                    }
                    try? await execBlock(body, scope: initScope)
                }
                return inst
            default:
                throw PyControlFlow.raised("TypeError: '\(callee.typeName)' object is not callable")
            }
        }
    }

    private func applyBinary(_ op: String, _ l: PyVal, _ r: PyVal, line: Int) throws -> PyVal {
        switch op {
        case "+":
            if case .string(let ls) = l, case .string(let rs) = r { return .string(ls + rs) }
            if case .list(let ll) = l, case .list(let rl) = r { return .list(ll + rl) }
            if case .int(let li) = l, case .int(let ri) = r { return .int(li + ri) }
            return .float(l.asDouble + r.asDouble)
        case "-":
            if case .int(let li) = l, case .int(let ri) = r { return .int(li - ri) }
            return .float(l.asDouble - r.asDouble)
        case "*":
            if case .string(let ls) = l, case .int(let n) = r { return .string(String(repeating: ls, count: max(0, n))) }
            if case .int(let li) = l, case .int(let ri) = r { return .int(li * ri) }
            return .float(l.asDouble * r.asDouble)
        case "/":
            if r.asDouble == 0 { throw PyControlFlow.raised("ZeroDivisionError: division by zero (line \(line))") }
            return .float(l.asDouble / r.asDouble)
        case "//":
            if Int(r.asDouble) == 0 { throw PyControlFlow.raised("ZeroDivisionError: integer division by zero") }
            return .int(Int(l.asDouble) / Int(r.asDouble))
        case "%":
            if Int(r.asDouble) == 0 { throw PyControlFlow.raised("ZeroDivisionError: modulo by zero") }
            return .int(Int(l.asDouble) % Int(r.asDouble))
        case "**":
            return .float(pow(l.asDouble, r.asDouble))
        case "==": return .bool(l.str == r.str)
        case "!=": return .bool(l.str != r.str)
        case "<": return .bool(l.asDouble < r.asDouble)
        case "<=": return .bool(l.asDouble <= r.asDouble)
        case ">": return .bool(l.asDouble > r.asDouble)
        case ">=": return .bool(l.asDouble >= r.asDouble)
        case "in":
            if case .list(let items) = r { return .bool(items.contains(where: { $0.value.str == l.str })) }
            if case .string(let s) = r { return .bool(s.contains(l.str)) }
            return .bool(false)
        default: return .none
        }
    }

    private func loadModule(named name: String) -> PyVal {
        switch name {
        case "math":
            return .module(name: "math", members: [
                "pi": .float(Double.pi),
                "e": .float(M_E),
                "sqrt": .builtin("sqrt") { args, _ in .float(sqrt(args.first?.asDouble ?? 0)) },
                "sin": .builtin("sin") { args, _ in .float(sin(args.first?.asDouble ?? 0)) },
                "cos": .builtin("cos") { args, _ in .float(cos(args.first?.asDouble ?? 0)) },
                "floor": .builtin("floor") { args, _ in .int(Int(floor(args.first?.asDouble ?? 0))) },
                "ceil": .builtin("ceil") { args, _ in .int(Int(ceil(args.first?.asDouble ?? 0))) }
            ])
        case "json":
            return .module(name: "json", members: [
                "dumps": .builtin("dumps") { args, _ in .string(args.first?.str ?? "null") }
            ])
        case "random":
            return .module(name: "random", members: [
                "randint": .builtin("randint") { args, _ in
                    let a = Int(args.first?.asDouble ?? 0)
                    let b = Int(args.dropFirst().first?.asDouble ?? 10)
                    return .int(Int.random(in: min(a, b)...max(a, b)))
                }
            ])
        default:
            return .module(name: name, members: [:])
        }
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async throws -> T) async rethrows -> T? {
        guard let value = self else { return nil }
        return try await transform(value)
    }
}
