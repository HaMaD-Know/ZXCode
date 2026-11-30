import XCTest
@testable import ZXCode

final class CompilerAndBuildTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "compiler-tests")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testWasmKitWATCompileAndWASIExecutionAndFuelLimit() async throws {
        let wasmMod = WasmCompilerModule()
        let watFile = tempRoot.appendingPathComponent("hello.wat")
        let watCode = """
        (module
          (import "wasi_snapshot_preview1" "fd_write"
            (func $fd_write (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (data (i32.const 8) "HELLO_WASI\\n")
          (func (export "_start")
            (i32.store (i32.const 0) (i32.const 8))
            (i32.store (i32.const 4) (i32.const 11))
            (drop (call $fd_write (i32.const 1) (i32.const 0) (i32.const 1) (i32.const 64)))
          )
        )
        """
        try watCode.write(to: watFile, atomically: true, encoding: .utf8)

        let outDir = tempRoot.appendingPathComponent("out")
        let compiled = await wasmMod.compile(CompilationRequest(projectRoot: tempRoot, sourceFiles: [watFile], outputDirectory: outDir, configuration: .debug, entryFile: watFile))
        XCTAssertTrue(compiled.success)
        XCTAssertEqual(compiled.artifactURLs.first?.pathExtension, "wasm")

        let execOut = await wasmMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: watFile, artifactURLs: compiled.artifactURLs))
        XCTAssertTrue(execOut.succeeded)
        XCTAssertTrue(execOut.stdout.contains("HELLO_WASI"))

        // Fuel limit check for infinite loop
        let loopWat = tempRoot.appendingPathComponent("loop.wat")
        try """
        (module
          (func (export "_start")
            (loop $l (br $l))
          )
        )
        """.write(to: loopWat, atomically: true, encoding: .utf8)
        let loopOut = await wasmMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: loopWat))
        XCTAssertFalse(loopOut.succeeded)
    }

    func testC99ToWasiWasmCompilationAndExecution() async throws {
        let cMod = CCompilerModule()
        let cFile = tempRoot.appendingPathComponent("main.c")
        let cCode = """
        #include <stdio.h>
        #define BASE 10
        int sum_to(int n) {
            int total = 0;
            for (int i = 1; i <= n; i = i + 1) {
                total = total + i;
            }
            return total;
        }
        int main() {
            int s = sum_to(5) + BASE;
            printf("SUM=%d\\n", s);
            return 0;
        }
        """
        try cCode.write(to: cFile, atomically: true, encoding: .utf8)

        let comp = await cMod.compile(CompilationRequest(projectRoot: tempRoot, sourceFiles: [cFile], outputDirectory: tempRoot.appendingPathComponent("build"), configuration: .release, entryFile: cFile))
        XCTAssertTrue(comp.success, "C99 compile failed: \(comp.diagnostics.map(\.message))")
        XCTAssertEqual(comp.artifactURLs.first?.pathExtension, "wasm")

        let runOut = await cMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: cFile, artifactURLs: comp.artifactURLs))
        XCTAssertTrue(runOut.succeeded, "C99 Wasm run failed: \(runOut.stderr)")
        XCTAssertTrue(runOut.stdout.contains("SUM=25"), "Unexpected C stdout: \(runOut.stdout)")

        // Syntax error diagnostic test
        let badC = tempRoot.appendingPathComponent("bad.c")
        try "int main() { return 1 }\n".write(to: badC, atomically: true, encoding: .utf8)
        let badComp = await cMod.compile(CompilationRequest(projectRoot: tempRoot, sourceFiles: [badC], outputDirectory: tempRoot.appendingPathComponent("build"), configuration: .debug, entryFile: badC))
        XCTAssertFalse(badComp.success)
        XCTAssertTrue(badComp.diagnostics.contains { $0.severity == .error })
    }

    func testCppJavaScriptAndTypeScriptModules() async throws {
        let cppMod = CppCompilerModule()
        let cppFile = tempRoot.appendingPathComponent("main.cpp")
        try """
        #include <iostream>
        int main() {
            int x = 7 * 6;
            std::cout << "ANS=" << x << std::endl;
            return 0;
        }
        """.write(to: cppFile, atomically: true, encoding: .utf8)
        let cppOut = await cppMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: cppFile))
        XCTAssertTrue(cppOut.succeeded)
        XCTAssertTrue(cppOut.stdout.contains("ANS=42"))

        let jsMod = JavaScriptEngineModule()
        let tsFile = tempRoot.appendingPathComponent("app.ts")
        try """
        interface User { name: string; }
        function hi(u: User): string { return "Hi " + u.name; }
        console.log(hi({ name: "iPad" }));
        """.write(to: tsFile, atomically: true, encoding: .utf8)
        let tsOut = await jsMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: tsFile))
        XCTAssertTrue(tsOut.succeeded, tsOut.stderr)
        XCTAssertTrue(tsOut.stdout.contains("Hi iPad"))
    }

    @MainActor
    func testPythonRuntimeWithRealBreakpointAndVariableInspection() async throws {
        let pyMod = PythonRuntimeModule()
        let pyFile = tempRoot.appendingPathComponent("debug_test.py")
        try """
        x = 12
        y = 30
        z = x + y
        print("TOTAL=" + str(z))
        """.write(to: pyFile, atomically: true, encoding: .utf8)

        let debugger = DebuggerEngine()
        debugger.toggleBreakpoint(fileURL: pyFile, line: 3)

        final class CapturingHook: PythonDebuggerHook, @unchecked Sendable {
            let bpLine: Int
            var capturedVars: [(String, String, String)] = []
            init(bpLine: Int) { self.bpLine = bpLine }
            func onStatement(snapshot: PythonDebugSnapshot) async -> Bool {
                if snapshot.line == bpLine {
                    capturedVars = snapshot.variables
                }
                return true
            }
        }

        let hook = CapturingHook(bpLine: 3)
        let out = await pyMod.run(ExecutionRequest(projectRoot: tempRoot, entryFile: pyFile), debuggerHook: hook)
        XCTAssertTrue(out.succeeded, out.stderr)
        XCTAssertTrue(out.stdout.contains("TOTAL=42"))
        XCTAssertTrue(hook.capturedVars.contains { $0.0 == "x" && $0.2 == "12" })
        XCTAssertTrue(hook.capturedVars.contains { $0.0 == "y" && $0.2 == "30" })
    }

    func testSwiftAnalyzerHonestSDKBoundaryAndErrorDetection() async throws {
        let swiftMod = SwiftAnalyzerModule()
        let validFile = tempRoot.appendingPathComponent("SampleView.swift")
        try """
        import SwiftUI
        struct SampleView: View {
            var body: some View { Text("Hello") }
        }
        """.write(to: validFile, atomically: true, encoding: .utf8)

        let validOut = await swiftMod.compile(CompilationRequest(projectRoot: tempRoot, sourceFiles: [validFile], outputDirectory: tempRoot, configuration: .debug))
        XCTAssertTrue(validOut.success)
        XCTAssertTrue(validOut.diagnostics.contains { $0.severity == .warning && $0.message.contains("iOS SDK") })

        let badFile = tempRoot.appendingPathComponent("Broken.swift")
        try "func broken() {\n  let a = (1 + 2\n".write(to: badFile, atomically: true, encoding: .utf8)
        let badOut = await swiftMod.compile(CompilationRequest(projectRoot: tempRoot, sourceFiles: [badFile], outputDirectory: tempRoot, configuration: .debug))
        XCTAssertFalse(badOut.success)
        XCTAssertTrue(badOut.diagnostics.contains { $0.severity == .error })
    }

    @MainActor
    func testLocalShellEngineSandboxAndCommands() async throws {
        let shell = LocalShellEngine(workspaceRoot: tempRoot)
        let mkdirOut = await shell.execute("mkdir sub")
        XCTAssertFalse(mkdirOut.isError)
        let escapeOut = await shell.execute("cd ../../")
        XCTAssertTrue(escapeOut.isError)

        let pyFile = tempRoot.appendingPathComponent("hello.py")
        try "print('SHELL_PY_OK')\n".write(to: pyFile, atomically: true, encoding: .utf8)
        let pyOut = await shell.execute("py hello.py")
        XCTAssertFalse(pyOut.isError)
        XCTAssertTrue(pyOut.text.contains("SHELL_PY_OK"))
    }
}
