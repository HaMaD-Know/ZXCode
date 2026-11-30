# ZXCode Architecture

## Module Layout

ZXCode is structured into clean, decoupled Swift modules inside a single iPadOS application target (`ZXCode`) tested by `ZXCodeTests`:

```
ZXCode/
├── Core/             # Shared domain models, Xcode-inspired theme system, keyboard shortcuts
├── Storage/          # Keychain secret store, Zip-Slip safe archive engine, workspace & bookmark manager
├── ProjectManager/   # Templates, Info.plist / Entitlements parser, .xcodeproj/.xcworkspace parser, project CRUD
├── Editor/           # 15+ language definitions, incremental highlighter, symbol/fold extractor, completion, UIKit editor
├── CompilerEngine/   # 7 modular backends: WasmKit, C99->WASM, C++, JS/TS (JSC), Python 3 VM, Swift/Obj-C analyzer
├── BuildSystem/      # Project -> Config -> Backend -> Artifacts -> Packaging pipeline + ZXShell sandboxed CLI
├── IPAEngine/        # .app bundle inspector (Info.plist, Mach-O ARM64, Frameworks, Signature) & unsigned IPA builder
├── AIEngine/         # BYOK OpenAI/Gemini/Anthropic/OpenRouter client + diff-reviewed Agent Mode with revert
├── Debugger/         # Breakpoints, Python step/variable inspection, runtime logs, .ips/.crash report parser
├── AssetManager/     # Image, SVG, PDF, Font, Audio/Video, .xcassets & AppIcon inspector/organizer
├── GitEngine/        # Local/remote Git via SwiftGitX (libgit2 1.9.2): init, clone, stage, commit, diff, branch, merge
├── UI/               # 14 Xcode-inspired iPadOS SwiftUI screens, resizable split panels, toolbar & inspectors
└── Resources/        # Info.plist, AccentColor, AppIcon-1024.png
```

## Build Pipeline Architecture

```
Project (Files + Metadata)
   │
   ▼
BuildConfiguration (Debug / Release, Target)
   │
   ▼
CompilerRegistry ──► Backend Selection
   │                    ├── WasmCompilerModule (WAT -> .wasm via WasmKit)
   │                    ├── CCompilerModule (C99 -> WASI .wasm binary)
   │                    ├── CppCompilerModule (C++ subset frontend & runtime)
   │                    ├── JavaScriptEngineModule (JS / TS -> JavaScriptCore)
   │                    ├── PythonRuntimeModule (Python 3 AST VM + DebuggerHook)
   │                    └── SwiftAnalyzerModule (Syntax/Structure + iOS SDK boundary check)
   ▼
Build Artifacts (.zxcode/build/Products/)
   │
   ▼
Packaging (ZXCode IPA Builder for compatible precompiled .app bundles)
```

## iPad Pro M2 (8 GB RAM) Performance Strategy

1. **Lazy Directory Indexing:** File trees expand directories on demand and skip `.git`, `DerivedData`, `node_modules`, and `.build` during recursive searches.
2. **Range-Limited Incremental Highlighting:** Large source files (>64 KB) re-highlight only the edited paragraph window and visible lines; full-file parses run off the main actor.
3. **Memory-Aware Build Guard:** `BuildEngine` queries `os_proc_available_memory()` before launching compilation tasks and records memory headroom in build logs.
4. **WasmKit Fuel Metering:** WebAssembly execution runs inside `WasmKit` with bounded fuel and preopened workspace sandbox directories so infinite loops cannot exhaust device RAM.
5. **No Background Daemons:** Compiler engines instantiate per run and release memory immediately after execution.
