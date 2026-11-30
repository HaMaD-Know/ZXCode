# iPadOS Platform Limitations & Engineering Honesty

ZXCode is engineered for real iPadOS execution (primary target: iPad Pro M2, iPadOS 18.0+) without remote Mac servers or cloud compilers. iPadOS enforces strict OS, security, and licensing boundaries compared to macOS:

## 1. Process Execution (`fork` / `execve` / Subprocesses)
- **Restriction:** iPadOS sandbox forbids spawning external child processes (`NSTask`/`Process`, `posix_spawn`, `fork`).
- **ZXCode Approach:** All supported compilers, VMs, Git (`libgit2`), ZIP (`ZIPFoundation`), and `ZXShell` run **in-process** as Swift/C libraries inside ZXCode's address space.
- **Limitation:** Arbitrary third-party macOS CLI binaries (`xcodebuild`, `clang`, `swiftc`, `npm`, `brew`, `ssh`) cannot be invoked on iPadOS. `ZXShell` explicitly advertises itself as a sandboxed workspace command environment.

## 2. Dynamic Code Generation & JIT Execution
- **Restriction:** Non-Apple iPad apps cannot allocate writable+executable (`MAP_JIT` / `W^X`) pages without special restricted entitlements (`com.apple.developer.cs.allow-jit`), so V8, LLVM MCJIT, and native ARM64 machine-code JITs fail at runtime on stock iPadOS.
- **ZXCode Approach:**
  - **WasmKit 0.5.0** executes WebAssembly via a pure-Swift bytecode interpreter (zero JIT).
  - **JavaScriptCore** uses Apple's system framework safely within iPadOS entitlements.
  - **PythonRuntimeModule** and **CppCompilerModule** execute via pure-Swift AST/VM evaluators.
  - **CCompilerModule** compiles C99 source directly into portable WASI `.wasm` bytecode executed on WasmKit.

## 3. Native iOS SDK Compilation & Linking
- **Restriction:** Apple's proprietary iOS SDK (`UIKit.framework`, `SwiftUI.framework`, `iPhoneOS.sdk` headers/TBD stubs) and `ld64`/`swiftc` are proprietary macOS tools that **cannot legally be redistributed** inside an iPad app.
- **ZXCode Approach:**
  - Full SwiftUI & UIKit project creation, editing, syntax highlighting, structural validation, `Info.plist` / `.entitlements` editing, `.xcodeproj` / `.xcworkspace` inspection, and `.xcassets` management work natively on iPad.
  - When building an iOS app target that imports Apple's proprietary frameworks, ZXCode reports an explicit, honest diagnostic distinguishing local syntax/structural checks from Apple iOS SDK linking.

## 4. Native Debugger Attachment (`ptrace` / LLDB)
- **Restriction:** iPadOS forbids attaching `ptrace` or `task_for_pid` to external or signed app processes.
- **ZXCode Approach:** Full breakpoints, call stack inspection, step-over/step-into, and live local variable inspection work natively for **Python** scripts via `DebuggerHook`, alongside stack-trace/console capture for **JS/TS**, **Wasm**, and **C/C++**, plus `.ips`/`.crash` report inspection.

## 5. Unsigned IPA Packaging & Installation
- **Clarification:** Packaging a compatible precompiled `.app` into `Payload/<App>.app` inside an `.ipa` archive is **not** source compilation, and an unsigned IPA is **not** signed with an Apple Distribution certificate.
- **Installation Reality:** Stock iPadOS refuses to install an unsigned IPA directly via AirDrop or Files tap. Users install unsigned IPAs using a compatible signing/sideloading workflow (such as AltStore, SideStore, Sideloadly, Xcode Devices & Simulators, or TrollStore on supported devices). ZXCode never fakes or silently strips existing signatures.
