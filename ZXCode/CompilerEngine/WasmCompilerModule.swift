import Foundation
import WasmKit
import WasmKitWASI
import WASI
import WAT

public final class WasmCompilerModule: CompilerModule, @unchecked Sendable {
    public let info = CompilerModuleInfo(
        id: "zxcode.wasmkit",
        name: "WasmKit WebAssembly & WASI",
        version: "WasmKit 0.5.0",
        languages: [.wat],
        arm64Supported: true,
        iPadOSCompatible: true,
        jitFree: true,
        license: "Apache-2.0 (SwiftWasm WasmKit)",
        memoryFootprint: "~8 MB base VM",
        executionMode: "Pure-Swift Register-Machine Interpreter (JIT-Free)",
        limitationsNote: "Supports WebAssembly MVP, SIMD, WASI Preview 1, and WAT text format with fuel metering. Component Model host plugins beyond WASI Preview 1 are not exposed.",
        capabilities: [.compile, .execute, .diagnostics]
    )

    public init() {}

    public func compile(_ request: CompilationRequest) async -> CompilationOutput {
        let start = Date()
        let fm = FileManager.default
        try? fm.createDirectory(at: request.outputDirectory, withIntermediateDirectories: true)

        var diagnostics: [Diagnostic] = []
        var artifacts: [URL] = []
        var logs: [String] = []

        let watFiles = request.sourceFiles.filter {
            let ext = $0.pathExtension.lowercased()
            return ext == "wat" || ext == "wast"
        }
        let wasmFiles = request.sourceFiles.filter { $0.pathExtension.lowercased() == "wasm" }

        if watFiles.isEmpty && wasmFiles.isEmpty {
            return CompilationOutput(
                success: false,
                diagnostics: [Diagnostic(severity: .error, message: "No .wat or .wasm files found.", source: info.name)],
                logs: ["No .wat or .wasm sources found."],
                durationMs: elapsedMs(since: start)
            )
        }

        for watFile in watFiles {
            do {
                let source = try String(contentsOf: watFile, encoding: .utf8)
                let bytes = try wat2wasm(source)
                _ = try parseWasm(bytes: bytes)
                let outName = watFile.deletingPathExtension().lastPathComponent + ".wasm"
                let outURL = request.outputDirectory.appendingPathComponent(outName)
                try Data(bytes).write(to: outURL, options: .atomic)
                artifacts.append(outURL)
                logs.append("Assembled \(watFile.lastPathComponent) -> \(outName) (\(bytes.count) bytes)")
            } catch {
                diagnostics.append(Diagnostic(
                    severity: .error,
                    message: "WAT/Wasm error: \(error)",
                    fileURL: watFile,
                    line: 1,
                    column: 1,
                    source: "WasmKit WAT"
                ))
            }
        }

        for wasmFile in wasmFiles {
            do {
                let data = try Data(contentsOf: wasmFile)
                _ = try parseWasm(bytes: Array(data))
                let outURL = request.outputDirectory.appendingPathComponent(wasmFile.lastPathComponent)
                if outURL.standardizedFileURL != wasmFile.standardizedFileURL {
                    try? fm.removeItem(at: outURL)
                    try fm.copyItem(at: wasmFile, to: outURL)
                }
                artifacts.append(outURL)
                logs.append("Validated binary WebAssembly module \(wasmFile.lastPathComponent) (\(data.count) bytes)")
            } catch {
                diagnostics.append(Diagnostic(
                    severity: .error,
                    message: "Invalid .wasm binary: \(error)",
                    fileURL: wasmFile,
                    line: 1,
                    column: 1,
                    source: "WasmKit"
                ))
            }
        }

        return CompilationOutput(
            success: !diagnostics.contains { $0.severity == .error },
            diagnostics: diagnostics,
            artifactURLs: artifacts,
            logs: logs,
            durationMs: elapsedMs(since: start)
        )
    }

    public func run(_ request: ExecutionRequest) async -> ExecutionOutput {
        let start = Date()
        let entry = request.entryFile
        var wasmURL: URL? = request.artifactURLs.first { $0.pathExtension.lowercased() == "wasm" }

        if wasmURL == nil {
            if entry.pathExtension.lowercased() == "wasm" {
                wasmURL = entry
            } else if entry.pathExtension.lowercased() == "wat" {
                let tempOut = request.projectRoot.appendingPathComponent(".zxcode/build/wasm", isDirectory: true)
                let compiled = await compile(CompilationRequest(
                    projectRoot: request.projectRoot,
                    sourceFiles: [entry],
                    outputDirectory: tempOut,
                    configuration: .debug,
                    entryFile: entry
                ))
                if !compiled.success {
                    return ExecutionOutput(
                        exitCode: 1,
                        stdout: "",
                        stderr: compiled.diagnostics.map(\.message).joined(separator: "\n"),
                        diagnostics: compiled.diagnostics,
                        durationMs: elapsedMs(since: start)
                    )
                }
                wasmURL = compiled.artifactURLs.first
            }
        }

        guard let targetWasm = wasmURL else {
            return ExecutionOutput(
                exitCode: 1,
                stdout: "",
                stderr: "No compiled .wasm artifact available to execute.",
                durationMs: elapsedMs(since: start)
            )
        }

        return executeWasmBinary(
            at: targetWasm,
            args: [targetWasm.lastPathComponent] + request.arguments,
            workingDirectory: request.projectRoot,
            fuelLimit: 10_000_000
        )
    }

    public func executeWasmBinary(
        at wasmURL: URL,
        args: [String] = ["module.wasm"],
        workingDirectory: URL,
        fuelLimit: UInt64 = 10_000_000
    ) -> ExecutionOutput {
        let start = Date()
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()

        // Close stdin write end immediately so EOF is signaled to guest if it reads stdin
        try? stdinPipe.fileHandleForWriting.close()

        var stdoutData = Data()
        var stderrData = Data()

        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            readGroup.leave()
        }

        var exitCode: Int32 = 0
        var runtimeErrorMessage: String?
        var diagnostics: [Diagnostic] = []

        do {
            let bytes = Array(try Data(contentsOf: wasmURL))
            let module = try parseWasm(bytes: bytes)

            var config = EngineConfiguration()
            config.fuelMetering = true
            let engine = Engine(configuration: config)
            let store = Store(engine: engine)
            store.fuel = Fuel(remaining: fuelLimit)

            let preopen = WASIBridgeToHost.Preopen(guestPath: "/workspace", hostPath: workingDirectory.path)
            let bridge = try WASIBridgeToHost(
                args: args,
                environment: ["HOME": "/workspace", "PWD": "/workspace"],
                preopens: [preopen],
                stdin: stdinPipe.fileHandleForReading.fileDescriptor,
                stdout: stdoutPipe.fileHandleForWriting.fileDescriptor,
                stderr: stderrPipe.fileHandleForWriting.fileDescriptor
            )

            exitCode = try bridge.runAndClose { wasi in
                var imports = Imports()
                wasi.link(to: &imports, store: store)
                let instance = try module.instantiate(store: store, imports: imports)
                if instance.exports[function: "_start"] != nil {
                    let code = try wasi.start(instance)
                    return Int32(bitPattern: code)
                } else if let mainFn = instance.exports[function: "main"] {
                    let results = try mainFn([])
                    if let first = results.first, case .i32(let v) = first {
                        return Int32(bitPattern: v)
                    }
                    return 0
                } else {
                    return 0
                }
            }
        } catch {
            exitCode = 1
            runtimeErrorMessage = "WasmKit execution error: \(error)"
            diagnostics.append(Diagnostic(
                severity: .error,
                message: runtimeErrorMessage ?? "Unknown Wasm trap",
                fileURL: wasmURL,
                line: 1,
                column: 1,
                source: "WasmKit"
            ))
        }

        try? stdoutPipe.fileHandleForWriting.close()
        try? stderrPipe.fileHandleForWriting.close()
        try? stdinPipe.fileHandleForReading.close()
        readGroup.wait()

        let stdoutStr = String(data: stdoutData, encoding: .utf8) ?? ""
        var stderrStr = String(data: stderrData, encoding: .utf8) ?? ""
        if let runtimeErrorMessage {
            stderrStr = stderrStr.isEmpty ? runtimeErrorMessage : "\(stderrStr)\n\(runtimeErrorMessage)"
        }

        return ExecutionOutput(
            exitCode: exitCode,
            stdout: stdoutStr,
            stderr: stderrStr,
            diagnostics: diagnostics,
            durationMs: elapsedMs(since: start)
        )
    }

    public func runSelfTest() async -> (passed: Bool, summary: String) {
        let tempDir = FileManager.default.temporaryDirectory
        let watURL = tempDir.appendingPathComponent("zx_selftest.wat")
        let watSource = """
        (module
          (import "wasi_snapshot_preview1" "fd_write"
            (func $fd_write (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (data (i32.const 8) "WASM_OK")
          (func (export "_start")
            (i32.store (i32.const 0) (i32.const 8))
            (i32.store (i32.const 4) (i32.const 7))
            (drop (call $fd_write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 64)))
          )
        )
        """
        try? watSource.write(to: watURL, atomically: true, encoding: .utf8)
        let out = await run(ExecutionRequest(projectRoot: tempDir, entryFile: watURL))
        try? FileManager.default.removeItem(at: watURL)
        let ok = out.succeeded && out.stdout.contains("WASM_OK")
        return (ok, ok ? "WasmKit 0.5.0 WAT->WASM + WASI verified (WASM_OK)." : "Failed: \(out.stderr)")
    }

    private func elapsedMs(since date: Date) -> Int {
        Int(Date().timeIntervalSince(date) * 1000)
    }
}
