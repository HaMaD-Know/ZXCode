import Foundation

public struct ShellCommandOutput: Sendable {
    public let text: String
    public let isError: Bool
    public let shouldClear: Bool

    public init(text: String, isError: Bool = false, shouldClear: Bool = false) {
        self.text = text
        self.isError = isError
        self.shouldClear = shouldClear
    }
}

@MainActor
public final class LocalShellEngine: ObservableObject {
    @Published public private(set) var currentDirectory: URL
    @Published public private(set) var transcript: [String] = [
        "ZXShell (Sandboxed iPadOS Workspace Environment)",
        "Note: iPadOS forbids arbitrary POSIX fork/execve. Commands run in-process within your active project.",
        "Type 'help' for supported commands."
    ]
    @Published public private(set) var commandHistory: [String] = []

    private var workspaceRoot: URL
    private let registry: CompilerRegistry

    public init(workspaceRoot: URL = StorageManager.shared.projectsDirectory, registry: CompilerRegistry = .shared) {
        self.workspaceRoot = workspaceRoot.standardizedFileURL
        self.currentDirectory = workspaceRoot.standardizedFileURL
        self.registry = registry
    }

    public func setWorkspaceRoot(_ root: URL) {
        self.workspaceRoot = root.standardizedFileURL
        self.currentDirectory = root.standardizedFileURL
    }

    @discardableResult
    public func execute(_ rawCommand: String) async -> ShellCommandOutput {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ShellCommandOutput(text: "") }

        commandHistory.append(trimmed)
        transcript.append("$ \(trimmed)")

        let parts = tokenizeArgs(trimmed)
        guard let cmd = parts.first else { return ShellCommandOutput(text: "") }
        let args = Array(parts.dropFirst())

        let result = await dispatch(cmd: cmd, args: args)
        if result.shouldClear {
            transcript.removeAll()
        } else if !result.text.isEmpty {
            transcript.append(result.text)
        }
        return result
    }

    private func dispatch(cmd: String, args: [String]) async -> ShellCommandOutput {
        let fm = FileManager.default
        switch cmd {
        case "help":
            return ShellCommandOutput(text: """
            Available sandboxed workspace commands:
              pwd, ls [-la], cd <dir>, tree
              cat <file>, head <file>, tail <file>, wc <file>, stat <path>
              mkdir <dir>, touch <file>, cp <src> <dst>, mv <src> <dst>, rm <path>
              find [pattern], grep <pattern> [file], echo <text>
              plutil <Info.plist>
              cc <file.c>        Compile C99 -> WASI .wasm and execute on WasmKit
              wat2wasm <file.wat> Assemble WAT -> .wasm
              wasm <file.wasm>   Execute WebAssembly module via WasmKit WASI
              js <file.js|ts>    Run JS/TS via JavaScriptCore
              py <file.py>       Run Python via ZXCode Python 3 VM
              zip <out.zip> <src>, unzip <archive.zip> [dest]
              uname, env, clear, help
            """)
        case "clear":
            return ShellCommandOutput(text: "", shouldClear: true)
        case "pwd":
            return ShellCommandOutput(text: relativePath(for: currentDirectory))
        case "uname":
            return ShellCommandOutput(text: "iPadOS ARM64 (ZXShell In-Process Sandbox)")
        case "env":
            return ShellCommandOutput(text: "WORKSPACE=\(workspaceRoot.path)\nPWD=\(currentDirectory.path)\nSHELL=ZXShell\nARCH=arm64")
        case "echo":
            return ShellCommandOutput(text: args.joined(separator: " "))
        case "ls":
            let showHidden = args.contains("-a") || args.contains("-la") || args.contains("-al")
            let pathArg = args.first { !$0.hasPrefix("-") }
            guard let target = resolveSafePath(pathArg ?? ".") else {
                return ShellCommandOutput(text: "ls: path outside workspace sandbox", isError: true)
            }
            guard let items = try? fm.contentsOfDirectory(at: target, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey]) else {
                return ShellCommandOutput(text: "ls: cannot access '\(pathArg ?? ".")'", isError: true)
            }
            let lines = items.filter { showHidden || !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
                .map { url -> String in
                    let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    return isDir ? "drwxr-xr-x  \(url.lastPathComponent)/" : String(format: "-rw-r--r-- %7d %@", size, url.lastPathComponent)
                }
            return ShellCommandOutput(text: lines.isEmpty ? "(empty)" : lines.joined(separator: "\n"))
        case "cd":
            let targetArg = args.first ?? "/"
            if targetArg == "/" {
                currentDirectory = workspaceRoot
                return ShellCommandOutput(text: "/")
            }
            guard let target = resolveSafePath(targetArg) else {
                return ShellCommandOutput(text: "cd: path escapes workspace sandbox", isError: true)
            }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: target.path, isDirectory: &isDir), isDir.boolValue else {
                return ShellCommandOutput(text: "cd: no such directory: \(targetArg)", isError: true)
            }
            currentDirectory = target
            return ShellCommandOutput(text: relativePath(for: currentDirectory))
        case "cat", "head", "tail":
            guard let fileArg = args.first, let fileURL = resolveSafePath(fileArg),
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                return ShellCommandOutput(text: "\(cmd): cannot read file", isError: true)
            }
            if cmd == "head" {
                return ShellCommandOutput(text: text.components(separatedBy: .newlines).prefix(10).joined(separator: "\n"))
            }
            if cmd == "tail" {
                return ShellCommandOutput(text: text.components(separatedBy: .newlines).suffix(10).joined(separator: "\n"))
            }
            return ShellCommandOutput(text: text)
        case "wc":
            guard let fileArg = args.first, let fileURL = resolveSafePath(fileArg),
                  let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
                return ShellCommandOutput(text: "wc: cannot read file", isError: true)
            }
            let lines = text.components(separatedBy: .newlines).count
            let words = text.split { $0.isWhitespace }.count
            return ShellCommandOutput(text: "  \(lines) lines  \(words) words  \(text.utf8.count) bytes")
        case "mkdir":
            guard let dirArg = args.first, let target = resolveSafePath(dirArg) else {
                return ShellCommandOutput(text: "mkdir: invalid path", isError: true)
            }
            do {
                try fm.createDirectory(at: target, withIntermediateDirectories: true)
                return ShellCommandOutput(text: "Created \(dirArg)")
            } catch {
                return ShellCommandOutput(text: error.localizedDescription, isError: true)
            }
        case "touch":
            guard let fileArg = args.first, let target = resolveSafePath(fileArg) else {
                return ShellCommandOutput(text: "touch: invalid path", isError: true)
            }
            if !fm.fileExists(atPath: target.path) {
                fm.createFile(atPath: target.path, contents: Data())
            }
            return ShellCommandOutput(text: "")
        case "rm":
            guard let arg = args.last, !arg.hasPrefix("-"), let target = resolveSafePath(arg), target != workspaceRoot else {
                return ShellCommandOutput(text: "rm: invalid or protected target", isError: true)
            }
            do {
                try fm.removeItem(at: target)
                return ShellCommandOutput(text: "Removed \(arg)")
            } catch {
                return ShellCommandOutput(text: error.localizedDescription, isError: true)
            }
        case "cp", "mv":
            guard args.count >= 2, let src = resolveSafePath(args[0]), let dst = resolveSafePath(args[1]) else {
                return ShellCommandOutput(text: "\(cmd): usage: \(cmd) <src> <dst>", isError: true)
            }
            do {
                if cmd == "cp" { try fm.copyItem(at: src, to: dst) } else { try fm.moveItem(at: src, to: dst) }
                return ShellCommandOutput(text: "")
            } catch {
                return ShellCommandOutput(text: error.localizedDescription, isError: true)
            }
        case "find", "tree":
            let filter = args.first
            var results: [String] = []
            if let enumerator = fm.enumerator(at: currentDirectory, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator {
                    let rel = relativePath(for: url)
                    if rel.contains("/.git/") { continue }
                    if let filter, !url.lastPathComponent.localizedCaseInsensitiveContains(filter) { continue }
                    results.append(rel)
                    if results.count >= 200 { break }
                }
            }
            return ShellCommandOutput(text: results.joined(separator: "\n"))
        case "grep":
            guard let pattern = args.first else {
                return ShellCommandOutput(text: "grep: usage: grep <pattern> [file]", isError: true)
            }
            var hits: [String] = []
            let targets: [URL]
            if args.count > 1, let single = resolveSafePath(args[1]) {
                targets = [single]
            } else {
                targets = (fm.enumerator(at: currentDirectory, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL]) ?? []
            }
            for url in targets {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                for (i, line) in text.components(separatedBy: .newlines).enumerated() where line.localizedCaseInsensitiveContains(pattern) {
                    hits.append("\(relativePath(for: url)):\(i + 1): \(line)")
                    if hits.count >= 100 { break }
                }
            }
            return ShellCommandOutput(text: hits.isEmpty ? "(no matches)" : hits.joined(separator: "\n"))
        case "plutil":
            guard let arg = args.first, let plistURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "plutil: file not found", isError: true)
            }
            let (errs, warns) = PlistInspector.validateInfoPlist(at: plistURL)
            if errs.isEmpty {
                return ShellCommandOutput(text: "\(arg): OK" + (warns.isEmpty ? "" : "\nWarnings:\n" + warns.joined(separator: "\n")))
            }
            return ShellCommandOutput(text: errs.joined(separator: "\n"), isError: true)
        case "cc":
            guard let arg = args.first, let fileURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "cc: specify a .c file", isError: true)
            }
            let out = await registry.cModule.run(ExecutionRequest(projectRoot: workspaceRoot, entryFile: fileURL))
            return formatExecOutput(out)
        case "wat2wasm":
            guard let arg = args.first, let fileURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "wat2wasm: specify a .wat file", isError: true)
            }
            let outDir = workspaceRoot.appendingPathComponent(".zxcode/build/wasm", isDirectory: true)
            let comp = await registry.wasmModule.compile(CompilationRequest(projectRoot: workspaceRoot, sourceFiles: [fileURL], outputDirectory: outDir, configuration: .debug, entryFile: fileURL))
            return ShellCommandOutput(text: (comp.logs + comp.diagnostics.map(\.message)).joined(separator: "\n"), isError: !comp.success)
        case "wasm":
            guard let arg = args.first, let fileURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "wasm: specify a .wasm or .wat file", isError: true)
            }
            let out = await registry.wasmModule.run(ExecutionRequest(projectRoot: workspaceRoot, entryFile: fileURL, arguments: Array(args.dropFirst())))
            return formatExecOutput(out)
        case "js":
            guard let arg = args.first, let fileURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "js: specify a .js or .ts file", isError: true)
            }
            let out = await registry.jsModule.run(ExecutionRequest(projectRoot: workspaceRoot, entryFile: fileURL))
            return formatExecOutput(out)
        case "py":
            guard let arg = args.first, let fileURL = resolveSafePath(arg) else {
                return ShellCommandOutput(text: "py: specify a .py file", isError: true)
            }
            let out = await registry.pythonModule.run(ExecutionRequest(projectRoot: workspaceRoot, entryFile: fileURL))
            return formatExecOutput(out)
        case "zip":
            guard args.count >= 2, let dst = resolveSafePath(args[0]), let src = resolveSafePath(args[1]) else {
                return ShellCommandOutput(text: "zip: usage: zip <out.zip> <source>", isError: true)
            }
            do {
                try SafeZipArchive.createArchive(from: src, to: dst)
                return ShellCommandOutput(text: "Created \(args[0])")
            } catch {
                return ShellCommandOutput(text: error.localizedDescription, isError: true)
            }
        case "unzip":
            guard let srcArg = args.first, let src = resolveSafePath(srcArg) else {
                return ShellCommandOutput(text: "unzip: usage: unzip <archive.zip> [dest]", isError: true)
            }
            let dst = args.count > 1 ? (resolveSafePath(args[1]) ?? currentDirectory) : currentDirectory
            do {
                let extracted = try SafeZipArchive.extract(zipURL: src, to: dst)
                return ShellCommandOutput(text: "Extracted \(extracted.count) file(s) safely.")
            } catch {
                return ShellCommandOutput(text: error.localizedDescription, isError: true)
            }
        default:
            return ShellCommandOutput(text: "\(cmd): command not supported in iPadOS ZXShell sandbox. Run 'help' for available commands.", isError: true)
        }
    }

    private func formatExecOutput(_ out: ExecutionOutput) -> ShellCommandOutput {
        let combined = [out.stdout, out.stderr].filter { !$0.isEmpty }.joined(separator: "\n")
        return ShellCommandOutput(text: combined.isEmpty ? "(exit code \(out.exitCode))" : combined, isError: !out.succeeded)
    }

    public func resolveSafePath(_ raw: String) -> URL? {
        let candidate: URL
        if raw.hasPrefix("/") {
            candidate = workspaceRoot.appendingPathComponent(String(raw.dropFirst())).standardizedFileURL
        } else {
            candidate = currentDirectory.appendingPathComponent(raw).standardizedFileURL
        }
        let rootPath = workspaceRoot.standardizedFileURL.path
        let candPath = candidate.path
        if candPath == rootPath || candPath.hasPrefix(rootPath + "/") {
            return candidate
        }
        return nil
    }

    private func relativePath(for url: URL) -> String {
        let rootPath = workspaceRoot.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path == rootPath { return "/" }
        return "/" + path.replacingOccurrences(of: rootPath + "/", with: "")
    }

    private func tokenizeArgs(_ command: String) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        var quoteChar: Character = "\""

        for ch in command {
            if inQuotes {
                if ch == quoteChar { inQuotes = false }
                else { current.append(ch) }
            } else if ch == "\"" || ch == "'" {
                inQuotes = true
                quoteChar = ch
            } else if ch.isWhitespace {
                if !current.isEmpty { result.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
