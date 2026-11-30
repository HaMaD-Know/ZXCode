import Foundation

public final class CppCompilerModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.cpp.subset",
        name: "ZXCode C++ Subset Frontend & Runtime",
        version: "1.0",
        languages: [.cpp],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "MIT (ZXCode)",
        memoryFootprint: "< 8 MB",
        executionMode: "In-Process C++ Frontend & AST Evaluator",
        limitationsNote: "Supports C++ classes, methods, std::cout/std::endl, std::string, std::vector, loops, conditionals, and recursion with file/line diagnostics. Full C++20 STL, templates, and native Mach-O Clang linking are unsupported on iPadOS.",
        capabilities: [.syntaxCheck, .compile, .execute, .diagnostics]
    )

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        let cppFiles = request.sourceFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "cpp" || ext == "cc" || ext == "cxx"
        }
        guard let entry = request.entryFile ?? cppFiles.first else {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No C++ source files found.", source: info.name)],
                logs: ["No .cpp files found."],
                durationMs: elapsedMs(since: start)
            )
        }

        do {
            let source = try String(contentsOf: entry, encoding: .utf8)
            let tokens = try CppLexer(source: source, fileURL: entry).tokenize()
            _ = try CppParser(tokens: tokens, fileURL: entry).parseProgram()
            return CompilationOutput(
                success: true,
                diagnostics: [],
                artifactURLs: [entry],
                logs: ["[C++] Validated \(entry.lastPathComponent) AST cleanly."],
                durationMs: elapsedMs(since: start)
            )
        } catch let err as CppDiagError {
            return CompilationOutput(success: false, diagnostics: [err.diagnostic], logs: [err.diagnostic.message], durationMs: elapsedMs(since: start))
        } catch {
            let diag = Diagnostic(severity: .error, message: error.localizedDescription, fileURL: entry, source: "C++")
            return CompilationOutput(success: false, diagnostics: [diag], logs: [error.localizedDescription], durationMs: elapsedMs(since: start))
        }
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        let start = Date()
        do {
            let source = try String(contentsOf: request.entryFile, encoding: .utf8)
            let tokens = try CppLexer(source: source, fileURL: request.entryFile).tokenize()
            let program = try CppParser(tokens: tokens, fileURL: request.entryFile).parseProgram()
            let runtime = CppRuntime(program: program, fileURL: request.entryFile)
            let (code, stdout) = try runtime.executeMain()
            return ExecutionOutput(exitCode: code, stdout: stdout, stderr: "", durationMs: elapsedMs(since: start))
        } catch let err as CppDiagError {
            return ExecutionOutput(
                exitCode: 1,
                stdout: "",
                stderr: "Line \(err.diagnostic.line): \(err.diagnostic.message)",
                diagnostics: [err.diagnostic],
                durationMs: elapsedMs(since: start)
            )
        } catch {
            return ExecutionOutput(exitCode: 1, stdout: "", stderr: error.localizedDescription, durationMs: elapsedMs(since: start))
        }
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("zx_cpp_selftest.cpp")
        let code = """
        #include <iostream>
        class Box {
        public:
            int val = 21;
            int doubled() { return val * 2; }
        };
        int main() {
            Box b;
            std::cout << "CPP_OK:" << b.doubled() << std::endl;
            return 0;
        }
        """
        try? code.write(to: temp, atomically: true, encoding: .utf8)
        let out = await run(ExecutionRequest(projectRoot: temp.deletingLastPathComponent(), entryFile: temp))
        try? FileManager.default.removeItem(at: temp)
        let ok = out.succeeded && out.stdout.contains("CPP_OK:42")
        return (ok, ok ? "C++ subset frontend & runtime verified (CPP_OK:42)." : "Failed: \(out.stderr)")
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}

private struct CppDiagError: Error {
    let diagnostic: Diagnostic
}

private enum CppTokenKind: Equatable {
    case ident(String)
    case intLit(Int)
    case doubleLit(Double)
    case stringLit(String)
    case op(String)
    case punct(Character)
    case eof
}

private struct CppToken {
    let kind: CppTokenKind
    let line: Int
}

private final class CppLexer {
    private let chars: [Character]
    private let fileURL: URL
    private var idx = 0
    private var line = 1

    init(source: String, fileURL: URL) {
        self.chars = Array(source)
        self.fileURL = fileURL
    }

    func tokenize() throws -> [CppToken] {
        var out: [CppToken] = []
        while idx < chars.count {
            let c = chars[idx]
            if c == "\n" { idx += 1; line += 1; continue }
            if c.isWhitespace { idx += 1; continue }
            if c == "#" {
                while idx < chars.count && chars[idx] != "\n" { idx += 1 }
                continue
            }
            if c == "/" && idx + 1 < chars.count && chars[idx + 1] == "/" {
                while idx < chars.count && chars[idx] != "\n" { idx += 1 }
                continue
            }
            if c == "/" && idx + 1 < chars.count && chars[idx + 1] == "*" {
                idx += 2
                while idx + 1 < chars.count && !(chars[idx] == "*" && chars[idx + 1] == "/") {
                    if chars[idx] == "\n" { line += 1 }
                    idx += 1
                }
                idx += 2; continue
            }
            if c == "\"" {
                let startLine = line
                idx += 1
                var s = ""
                while idx < chars.count && chars[idx] != "\"" {
                    if chars[idx] == "\\" && idx + 1 < chars.count {
                        let e = chars[idx + 1]
                        s.append(e == "n" ? "\n" : (e == "t" ? "\t" : e))
                        idx += 2
                    } else {
                        s.append(chars[idx]); idx += 1
                    }
                }
                guard idx < chars.count else {
                    throw CppDiagError(diagnostic: Diagnostic(severity: .error, message: "Unterminated C++ string.", fileURL: fileURL, line: startLine, source: "C++"))
                }
                idx += 1
                out.append(CppToken(kind: .stringLit(s), line: startLine))
                continue
            }
            if c.isNumber {
                var num = ""
                var isDouble = false
                while idx < chars.count && (chars[idx].isNumber || chars[idx] == ".") {
                    if chars[idx] == "." { isDouble = true }
                    num.append(chars[idx]); idx += 1
                }
                if isDouble {
                    out.append(CppToken(kind: .doubleLit(Double(num) ?? 0), line: line))
                } else {
                    out.append(CppToken(kind: .intLit(Int(num) ?? 0), line: line))
                }
                continue
            }
            if c.isLetter || c == "_" {
                var w = ""
                while idx < chars.count && (chars[idx].isLetter || chars[idx].isNumber || chars[idx] == "_") {
                    w.append(chars[idx]); idx += 1
                }
                out.append(CppToken(kind: .ident(w), line: line))
                continue
            }
            let two = idx + 1 < chars.count ? String([c, chars[idx + 1]]) : ""
            if ["<<", ">>", "::", "==", "!=", "<=", ">=", "&&", "||", "++", "--"].contains(two) {
                out.append(CppToken(kind: .op(two), line: line))
                idx += 2
                continue
            }
            if "+-*/%<>=!&|".contains(c) {
                out.append(CppToken(kind: .op(String(c)), line: line))
                idx += 1
                continue
            }
            if "(){}[];,.".contains(c) {
                out.append(CppToken(kind: .punct(c), line: line))
                idx += 1
                continue
            }
            idx += 1
        }
        out.append(CppToken(kind: .eof, line: line))
        return out
    }
}

private indirect enum CppExpr {
    case intLit(Int)
    case doubleLit(Double)
    case stringLit(String)
    case boolLit(Bool)
    case ident(String)
    case unary(String, CppExpr)
    case binary(String, CppExpr, CppExpr)
    case assign(String, CppExpr)
    case call(String, [CppExpr])
    case memberAccess(CppExpr, String)
    case memberCall(CppExpr, String, [CppExpr])
    case indexAccess(CppExpr, CppExpr)
}

private indirect enum CppStmt {
    case block([CppStmt])
    case varDecl(type: String, name: String, initExpr: CppExpr?)
    case expr(CppExpr)
    case cout([CppExpr])
    case ifStmt(CppExpr, CppStmt, CppStmt?)
    case whileStmt(CppExpr, CppStmt)
    case forStmt(CppStmt?, CppExpr?, CppExpr?, CppStmt)
    case returnStmt(CppExpr?)
}

private struct CppFunctionDecl {
    let name: String
    let params: [String]
    let body: [CppStmt]
}

private struct CppClassDecl {
    let name: String
    let fields: [(name: String, initExpr: CppExpr?)]
    let methods: [String: CppFunctionDecl]
}

private struct CppProgramAST {
    let classes: [String: CppClassDecl]
    let functions: [String: CppFunctionDecl]
}

private final class CppParser {
    private let tokens: [CppToken]
    private let fileURL: URL
    private var pos = 0

    init(tokens: [CppToken], fileURL: URL) {
        self.tokens = tokens
        self.fileURL = fileURL
    }

    private var current: CppToken { tokens[min(pos, tokens.count - 1)] }

    func parseProgram() throws -> CppProgramAST {
        var classes: [String: CppClassDecl] = [:]
        var functions: [String: CppFunctionDecl] = [:]

        while current.kind != .eof {
            if case .ident("using") = current.kind {
                while current.kind != .punct(";") && current.kind != .eof { pos += 1 }
                if current.kind == .punct(";") { pos += 1 }
                continue
            }
            if case .ident(let kw) = current.kind, kw == "class" || kw == "struct" {
                let cls = try parseClass()
                classes[cls.name] = cls
                continue
            }
            let fn = try parseFunction()
            functions[fn.name] = fn
        }
        return CppProgramAST(classes: classes, functions: functions)
    }

    private func parseTypeName() -> String {
        var t = ""
        if case .ident(let first) = current.kind {
            t = first; pos += 1
            if current.kind == .op("::") {
                pos += 1
                if case .ident(let second) = current.kind {
                    t += "::" + second; pos += 1
                }
            }
            if current.kind == .op("<") {
                pos += 1
                var depth = 1
                while depth > 0 && current.kind != .eof {
                    if current.kind == .op("<") { depth += 1 }
                    else if current.kind == .op(">") { depth -= 1 }
                    pos += 1
                }
            }
            while current.kind == .op("&") || current.kind == .op("*") { pos += 1 }
        }
        return t
    }

    private func parseClass() throws -> CppClassDecl {
        pos += 1 // class/struct
        guard case .ident(let className) = current.kind else {
            throw err("Expected class name.")
        }
        pos += 1
        try expectPunct("{")
        var fields: [(String, CppExpr?)] = []
        var methods: [String: CppFunctionDecl] = [:]

        while current.kind != .punct("}") && current.kind != .eof {
            if case .ident(let acc) = current.kind, ["public", "private", "protected"].contains(acc) {
                pos += 1
                while current.kind == .op(":") || (current.kind == .punct(":")) { pos += 1 }
                // Handle single ':' tokenized as unknown? Wait: ':' alone wasn't in punct; let's check next token
                continue
            }
            // Lookahead to distinguish field vs method
            let savePos = pos
            _ = parseTypeName()
            guard case .ident(let memberName) = current.kind else {
                pos = savePos + 1
                continue
            }
            pos += 1
            if current.kind == .punct("(") {
                pos = savePos
                let fn = try parseFunction()
                methods[fn.name] = fn
            } else {
                var initExpr: CppExpr?
                if current.kind == .op("=") {
                    pos += 1
                    initExpr = try parseExpr()
                }
                if current.kind == .punct(";") { pos += 1 }
                fields.append((memberName, initExpr))
            }
        }
        try expectPunct("}")
        if current.kind == .punct(";") { pos += 1 }
        return CppClassDecl(name: className, fields: fields, methods: methods)
    }

    private func parseFunction() throws -> CppFunctionDecl {
        _ = parseTypeName()
        guard case .ident(let name) = current.kind else {
            throw err("Expected function name.")
        }
        pos += 1
        try expectPunct("(")
        var params: [String] = []
        if current.kind != .punct(")") {
            repeat {
                _ = parseTypeName()
                if case .ident(let pName) = current.kind {
                    params.append(pName); pos += 1
                }
            } while matchPunct(",")
        }
        try expectPunct(")")
        try expectPunct("{")
        var body: [CppStmt] = []
        while current.kind != .punct("}") && current.kind != .eof {
            body.append(try parseStmt())
        }
        try expectPunct("}")
        return CppFunctionDecl(name: name, params: params, body: body)
    }

    private func parseStmt() throws -> CppStmt {
        if current.kind == .punct("{") {
            pos += 1
            var stmts: [CppStmt] = []
            while current.kind != .punct("}") && current.kind != .eof { stmts.append(try parseStmt()) }
            try expectPunct("}")
            return .block(stmts)
        }
        if case .ident("if") = current.kind {
            pos += 1; try expectPunct("("); let c = try parseExpr(); try expectPunct(")")
            let t = try parseStmt()
            var e: CppStmt?
            if case .ident("else") = current.kind { pos += 1; e = try parseStmt() }
            return .ifStmt(c, t, e)
        }
        if case .ident("while") = current.kind {
            pos += 1; try expectPunct("("); let c = try parseExpr(); try expectPunct(")")
            return .whileStmt(c, try parseStmt())
        }
        if case .ident("for") = current.kind {
            pos += 1; try expectPunct("(")
            var initS: CppStmt?
            if current.kind != .punct(";") { initS = try parseStmt() } else { pos += 1 }
            var cond: CppExpr?
            if current.kind != .punct(";") { cond = try parseExpr() }
            try expectPunct(";")
            var step: CppExpr?
            if current.kind != .punct(")") { step = try parseExpr() }
            try expectPunct(")")
            return .forStmt(initS, cond, step, try parseStmt())
        }
        if case .ident("return") = current.kind {
            pos += 1
            var e: CppExpr?
            if current.kind != .punct(";") { e = try parseExpr() }
            try expectPunct(";")
            return .returnStmt(e)
        }
        // std::cout or cout
        if isCoutStart() {
            if case .ident("std") = current.kind { pos += 2 }
            pos += 1 // cout
            var items: [CppExpr] = []
            while current.kind == .op("<<") {
                pos += 1
                items.append(try parseAdd())
            }
            try expectPunct(";")
            return .cout(items)
        }
        // Variable declaration check
        if isTypeStart() {
            let tName = parseTypeName()
            guard case .ident(let varName) = current.kind else { throw err("Expected variable name.") }
            pos += 1
            var initExpr: CppExpr?
            if current.kind == .op("=") {
                pos += 1; initExpr = try parseExpr()
            }
            try expectPunct(";")
            return .varDecl(type: tName, name: varName, initExpr: initExpr)
        }

        let expr = try parseExpr()
        try expectPunct(";")
        return .expr(expr)
    }

    private func isCoutStart() -> Bool {
        if case .ident("cout") = current.kind { return true }
        if case .ident("std") = current.kind,
           tokens[min(pos + 1, tokens.count - 1)].kind == .op("::"),
           case .ident("cout") = tokens[min(pos + 2, tokens.count - 1)].kind {
            return true
        }
        return false
    }

    private func isTypeStart() -> Bool {
        guard case .ident(let w) = current.kind else { return false }
        if ["int", "double", "float", "bool", "char", "auto", "string", "vector"].contains(w) { return true }
        if w == "std" && tokens[min(pos + 1, tokens.count - 1)].kind == .op("::") {
            if case .ident(let n) = tokens[min(pos + 2, tokens.count - 1)].kind, n != "cout" && n != "endl" {
                return true
            }
        }
        // Custom class declaration: ClassName varName...
        if case .ident(_) = tokens[min(pos + 1, tokens.count - 1)].kind {
            return true
        }
        return false
    }

    private func parseExpr() throws -> CppExpr {
        let lhs = try parseOr()
        if current.kind == .op("=") {
            pos += 1
            let rhs = try parseExpr()
            if case .ident(let name) = lhs {
                return .assign(name, rhs)
            }
            throw err("Invalid assignment target.")
        }
        return lhs
    }

    private func parseOr() throws -> CppExpr {
        var e = try parseAnd()
        while current.kind == .op("||") { pos += 1; e = .binary("||", e, try parseAnd()) }
        return e
    }

    private func parseAnd() throws -> CppExpr {
        var e = try parseComp()
        while current.kind == .op("&&") { pos += 1; e = .binary("&&", e, try parseComp()) }
        return e
    }

    private func parseComp() throws -> CppExpr {
        var e = try parseAdd()
        while case .op(let o) = current.kind, ["==", "!=", "<", "<=", ">", ">="].contains(o) {
            pos += 1; e = .binary(o, e, try parseAdd())
        }
        return e
    }

    private func parseAdd() throws -> CppExpr {
        var e = try parseMul()
        while case .op(let o) = current.kind, o == "+" || o == "-" {
            pos += 1; e = .binary(o, e, try parseMul())
        }
        return e
    }

    private func parseMul() throws -> CppExpr {
        var e = try parsePostfix()
        while case .op(let o) = current.kind, ["*", "/", "%"].contains(o) {
            pos += 1; e = .binary(o, e, try parsePostfix())
        }
        return e
    }

    private func parsePostfix() throws -> CppExpr {
        var e = try parsePrimary()
        while true {
            if current.kind == .punct(".") {
                pos += 1
                guard case .ident(let member) = current.kind else { throw err("Expected member name.") }
                pos += 1
                if current.kind == .punct("(") {
                    pos += 1
                    var args: [CppExpr] = []
                    if current.kind != .punct(")") {
                        repeat { args.append(try parseExpr()) } while matchPunct(",")
                    }
                    try expectPunct(")")
                    e = .memberCall(e, member, args)
                } else {
                    e = .memberAccess(e, member)
                }
            } else if current.kind == .punct("[") {
                pos += 1
                let idxExpr = try parseExpr()
                try expectPunct("]")
                e = .indexAccess(e, idxExpr)
            } else if current.kind == .op("++") {
                pos += 1
                if case .ident(let name) = e {
                    e = .assign(name, .binary("+", .ident(name), .intLit(1)))
                }
            } else {
                break
            }
        }
        return e
    }

    private func parsePrimary() throws -> CppExpr {
        switch current.kind {
        case .intLit(let v): pos += 1; return .intLit(v)
        case .doubleLit(let d): pos += 1; return .doubleLit(d)
        case .stringLit(let s): pos += 1; return .stringLit(s)
        case .ident("true"): pos += 1; return .boolLit(true)
        case .ident("false"): pos += 1; return .boolLit(false)
        case .ident("std"):
            pos += 1
            if current.kind == .op("::") { pos += 1 }
            if case .ident("endl") = current.kind { pos += 1; return .stringLit("\n") }
            if case .ident(let n) = current.kind { pos += 1; return .ident(n) }
            return .ident("std")
        case .ident("endl"):
            pos += 1; return .stringLit("\n")
        case .ident(let name):
            pos += 1
            if current.kind == .punct("(") {
                pos += 1
                var args: [CppExpr] = []
                if current.kind != .punct(")") {
                    repeat { args.append(try parseExpr()) } while matchPunct(",")
                }
                try expectPunct(")")
                return .call(name, args)
            }
            return .ident(name)
        case .op("-"):
            pos += 1; return .unary("-", try parsePostfix())
        case .op("!"):
            pos += 1; return .unary("!", try parsePostfix())
        case .punct("("):
            pos += 1; let inner = try parseExpr(); try expectPunct(")"); return inner
        default:
            throw err("Unexpected token in C++ expression.")
        }
    }

    private func matchPunct(_ ch: Character) -> Bool {
        if current.kind == .punct(ch) { pos += 1; return true }
        return false
    }

    private func expectPunct(_ ch: Character) throws {
        guard current.kind == .punct(ch) else { throw err("Expected '\(ch)'.") }
        pos += 1
    }

    private func err(_ message: String) -> CppDiagError {
        CppDiagError(diagnostic: Diagnostic(severity: .error, message: message, fileURL: fileURL, line: current.line, source: "C++"))
    }
}

private indirect enum CppVal {
    case int(Int)
    case double(Double)
    case string(String)
    case bool(Bool)
    case array([CppVal])
    case object(className: String, fields: [String: CppVal])
    case void

    var asString: String {
        switch self {
        case .int(let i): return "\(i)"
        case .double(let d): return "\(d)"
        case .string(let s): return s
        case .bool(let b): return b ? "1" : "0"
        case .array(let a): return "[\(a.map(\.asString).joined(separator: ", "))]"
        case .object(let c, _): return "<\(c)>"
        case .void: return ""
        }
    }

    var asInt: Int {
        switch self {
        case .int(let i): return i
        case .double(let d): return Int(d)
        case .bool(let b): return b ? 1 : 0
        default: return 0
        }
    }

    var asBool: Bool {
        switch self {
        case .bool(let b): return b
        case .int(let i): return i != 0
        case .double(let d): return d != 0
        case .string(let s): return !s.isEmpty
        default: return false
        }
    }
}

private enum CppSignal: Error { case returnVal(CppVal) }

private final class CppRuntime {
    private let program: CppProgramAST
    private let fileURL: URL
    private var output = ""

    init(program: CppProgramAST, fileURL: URL) {
        self.program = program
        self.fileURL = fileURL
    }

    func executeMain() throws -> (Int32, String) {
        guard let main = program.functions["main"] else {
            throw CppDiagError(diagnostic: Diagnostic(severity: .error, message: "Missing 'main()' function.", fileURL: fileURL, line: 1, source: "C++"))
        }
        var scope: [String: CppVal] = [:]
        do {
            for stmt in main.body { try exec(stmt, scope: &scope, selfObj: nil) }
        } catch CppSignal.returnVal(let v) {
            return (Int32(v.asInt), output)
        }
        return (0, output)
    }

    private func exec(_ stmt: CppStmt, scope: inout [String: CppVal], selfObj: String?) throws {
        switch stmt {
        case .block(let stmts):
            for s in stmts { try exec(s, scope: &scope, selfObj: selfObj) }
        case .varDecl(let type, let name, let initExpr):
            if let cls = program.classes[type] {
                var fields: [String: CppVal] = [:]
                for (fName, fExpr) in cls.fields {
                    fields[fName] = try fExpr.map { try eval($0, scope: &scope, selfObj: nil) } ?? .int(0)
                }
                scope[name] = .object(className: cls.name, fields: fields)
            } else if type.contains("vector") {
                scope[name] = .array([])
            } else if let initExpr {
                scope[name] = try eval(initExpr, scope: &scope, selfObj: selfObj)
            } else {
                scope[name] = type.contains("string") ? .string("") : .int(0)
            }
        case .expr(let e):
            _ = try eval(e, scope: &scope, selfObj: selfObj)
        case .cout(let items):
            for item in items {
                let v = try eval(item, scope: &scope, selfObj: selfObj)
                output += v.asString
            }
        case .ifStmt(let cond, let t, let e):
            if try eval(cond, scope: &scope, selfObj: selfObj).asBool {
                try exec(t, scope: &scope, selfObj: selfObj)
            } else if let e {
                try exec(e, scope: &scope, selfObj: selfObj)
            }
        case .whileStmt(let cond, let body):
            var steps = 0
            while try eval(cond, scope: &scope, selfObj: selfObj).asBool {
                steps += 1
                if steps > 100_000 { break }
                try exec(body, scope: &scope, selfObj: selfObj)
            }
        case .forStmt(let initS, let cond, let step, let body):
            if let initS { try exec(initS, scope: &scope, selfObj: selfObj) }
            var steps = 0
            while true {
                if let cond, !(try eval(cond, scope: &scope, selfObj: selfObj).asBool) { break }
                steps += 1
                if steps > 100_000 { break }
                try exec(body, scope: &scope, selfObj: selfObj)
                if let step { _ = try eval(step, scope: &scope, selfObj: selfObj) }
            }
        case .returnStmt(let expr):
            let v = try expr.map { try eval($0, scope: &scope, selfObj: selfObj) } ?? .void
            throw CppSignal.returnVal(v)
        }
    }

    private func eval(_ expr: CppExpr, scope: inout [String: CppVal], selfObj: String?) throws -> CppVal {
        switch expr {
        case .intLit(let i): return .int(i)
        case .doubleLit(let d): return .double(d)
        case .stringLit(let s): return .string(s)
        case .boolLit(let b): return .bool(b)
        case .ident(let name):
            if let v = scope[name] { return v }
            if let selfObj, case .object(_, let fields) = scope[selfObj], let fv = fields[name] {
                return fv
            }
            return .int(0)
        case .assign(let name, let rhs):
            let val = try eval(rhs, scope: &scope, selfObj: selfObj)
            if scope[name] != nil {
                scope[name] = val
            } else if let selfObj, case .object(let cls, var fields) = scope[selfObj], fields[name] != nil {
                fields[name] = val
                scope[selfObj] = .object(className: cls, fields: fields)
            } else {
                scope[name] = val
            }
            return val
        case .unary(let op, let inner):
            let v = try eval(inner, scope: &scope, selfObj: selfObj)
            return op == "-" ? .int(-v.asInt) : .bool(!v.asBool)
        case .binary(let op, let lhs, let rhs):
            let l = try eval(lhs, scope: &scope, selfObj: selfObj)
            let r = try eval(rhs, scope: &scope, selfObj: selfObj)
            switch op {
            case "+":
                if case .string(let ls) = l { return .string(ls + r.asString) }
                return .int(l.asInt + r.asInt)
            case "-": return .int(l.asInt - r.asInt)
            case "*": return .int(l.asInt * r.asInt)
            case "/": return .int(r.asInt == 0 ? 0 : l.asInt / r.asInt)
            case "%": return .int(r.asInt == 0 ? 0 : l.asInt % r.asInt)
            case "==": return .bool(l.asString == r.asString)
            case "!=": return .bool(l.asString != r.asString)
            case "<": return .bool(l.asInt < r.asInt)
            case "<=": return .bool(l.asInt <= r.asInt)
            case ">": return .bool(l.asInt > r.asInt)
            case ">=": return .bool(l.asInt >= r.asInt)
            case "&&": return .bool(l.asBool && r.asBool)
            case "||": return .bool(l.asBool || r.asBool)
            default: return .int(0)
            }
        case .call(let name, let args):
            guard let fn = program.functions[name] else { return .void }
            var childScope: [String: CppVal] = [:]
            for (i, p) in fn.params.enumerated() where i < args.count {
                childScope[p] = try eval(args[i], scope: &scope, selfObj: selfObj)
            }
            do {
                for s in fn.body { try exec(s, scope: &childScope, selfObj: nil) }
            } catch CppSignal.returnVal(let v) {
                return v
            }
            return .void
        case .memberAccess(let target, let member):
            let obj = try eval(target, scope: &scope, selfObj: selfObj)
            if case .object(_, let fields) = obj { return fields[member] ?? .int(0) }
            return .int(0)
        case .memberCall(let target, let method, let args):
            if case .ident(let varName) = target, case .array(var arr) = scope[varName] {
                if method == "push_back", let first = args.first {
                    arr.append(try eval(first, scope: &scope, selfObj: selfObj))
                    scope[varName] = .array(arr)
                    return .void
                } else if method == "size" {
                    return .int(arr.count)
                }
            }
            if case .ident(let objVar) = target,
               case .object(let clsName, _) = scope[objVar],
               let cls = program.classes[clsName],
               let fn = cls.methods[method] {
                var methodScope = scope
                for (i, p) in fn.params.enumerated() where i < args.count {
                    methodScope[p] = try eval(args[i], scope: &scope, selfObj: selfObj)
                }
                var ret: CppVal = .void
                do {
                    for s in fn.body { try exec(s, scope: &methodScope, selfObj: objVar) }
                } catch CppSignal.returnVal(let v) {
                    ret = v
                }
                scope[objVar] = methodScope[objVar]
                return ret
            }
            return .void
        case .indexAccess(let target, let idxExpr):
            let arr = try eval(target, scope: &scope, selfObj: selfObj)
            let idx = try eval(idxExpr, scope: &scope, selfObj: selfObj).asInt
            if case .array(let items) = arr, idx >= 0 && idx < items.count {
                return items[idx]
            }
            return .int(0)
        }
    }
}
