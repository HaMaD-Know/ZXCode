# ZXCode

**ZXCode** is a native iPadOS IDE and local-first development environment inspired by Apple's Xcode, built in Swift and SwiftUI for ARM64 iPadOS (primary target: iPad Pro M2, 8 GB RAM, iPadOS 18.0+).

## Core Philosophy

- **100% Local-First & Offline-Capable:** No remote Mac, cloud build server, or GitHub account is required at runtime.
- **Honest Engineering:** Platform boundaries enforced by iPadOS (no arbitrary `fork()`/`execve()`, no dynamic JIT without restricted entitlements, no bundled proprietary Apple iOS SDK) are clearly surfaced and documented—never faked.
- **Unsigned IPA Distribution:** ZXCode itself is compiled via GitHub Actions (`macos-26`, `CODE_SIGNING_ALLOWED=NO`) into a verifiable unsigned ARM64 `.ipa`.

## Key Capabilities

- **Xcode-Inspired iPad Workspace:** Dark mode default + Light mode, resizable Navigator (9 tabs), Multi-tab/Split Editor, Inspector (5 tabs), Bottom Console/Debugger/Shell panel, hardware keyboard shortcuts, trackpad hover, and Apple Pencil compatibility.
- **Multi-Language Code Editor:** Syntax highlighting, auto-indentation, bracket matching, code folding, symbol navigation, autocomplete, find & replace (regex), inline error squiggles, and clickable breakpoints across 15+ languages (Swift, Objective-C, C, C++, JavaScript, TypeScript, Python, HTML, CSS, JSON, XML, YAML, Lua, Rust, Kotlin, WAT).
- **Modular Local Compiler & Execution Engine:**
  - **C99 → WASI WebAssembly Compiler** (real preprocessor, lexer, parser, type checker, LEB128 `.wasm` binary emitter + execution on WasmKit)
  - **WebAssembly (WAT & `.wasm`)** via **WasmKit 0.5.0** (pure-Swift JIT-free WASI Preview 1 VM with fuel metering)
  - **C++ Subset Compiler & Runtime** (`std::cout`, classes, vectors, diagnostics)
  - **JavaScript & TypeScript** via Apple **JavaScriptCore** + TypeScript type-stripping transpiler
  - **Python 3 Runtime** (pure-Swift lexer/parser/VM with real breakpoint, step, and variable inspection)
  - **Swift & Objective-C Structural Analyzer** (syntax/structure validation + honest iOS SDK linking diagnostics)
- **ZXCode IPA Builder:** Inspects compatible `.app` bundles (Info.plist, Mach-O ARM64 headers, Frameworks, resources, signing status), packages `Payload/<App>.app` into an unsigned `.ipa`, verifies the archive + SHA-256 checksum, and exports via the iPadOS Files app.
- **Project & Xcode Format Support:** Create projects from 8 templates, import folders or ZIPs (with Zip-Slip protection), inspect `.xcodeproj/project.pbxproj`, `.xcworkspace`, `Info.plist`, `.entitlements`, and `.xcassets`.
- **Git Integration (Optional):** Local `init`, `clone`, `status`, `stage`, `commit`, `diff`, `branch`, `switch`, `fetch`, `push`, `pull`, conflict inspection, and commit history via **SwiftGitX (`libgit2`)**.
- **AI Coding Assistant (Optional):** Bring-your-own Keychain-stored API key for OpenAI, Gemini, Anthropic, OpenRouter, or custom OpenAI-compatible endpoints, including diff-reviewed Agent Mode with one-click revert.

## Documentation

- [Architecture](Documentation/ARCHITECTURE.md)
- [iPadOS Platform Limitations](Documentation/IPADOS_LIMITATIONS.md)
- [Compiler Compatibility Matrix](Documentation/COMPILER_MATRIX.md)
- [Release & Unsigned IPA Guide](Documentation/RELEASE_GUIDE.md)
