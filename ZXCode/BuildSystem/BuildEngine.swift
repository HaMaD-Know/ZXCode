import Foundation
import os

@MainActor
public final class BuildEngine: ObservableObject {
    @Published public private(set) var isBuilding = false
    @Published public private(set) var phase: BuildPhase = .idle
    @Published public private(set) var progress: Double = 0
    @Published public var selectedConfiguration: BuildConfiguration = .debug
    @Published public var selectedTarget: BuildTarget?
    @Published public private(set) var availableTargets: [BuildTarget] = []
    @Published public private(set) var logs: [BuildLogEntry] = []
    @Published public private(set) var diagnostics: [Diagnostic] = []
    @Published public private(set) var artifacts: [BuildArtifact] = []
    @Published public private(set) var history: [BuildHistoryRecord] = []
    @Published public private(set) var precompiledAppBundles: [URL] = []

    private let registry: CompilerRegistry
    private var currentTask: Task<Void, Never>?

    public init(registry: CompilerRegistry = .shared) {
        self.registry = registry
    }

    public func refreshTargets(for project: ZXProject?, config: ZXProjectConfig?, indexedFiles: [URL]) {
        guard let project else {
            availableTargets = []
            selectedTarget = nil
            precompiledAppBundles = []
            return
        }

        let kind = config?.kind ?? project.kind
        let entryURL: URL? = {
            if let entry = config?.entryFile, !entry.isEmpty {
                let candidate = project.rootURL.appendingPathComponent(entry)
                if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            }
            return indexedFiles.first(where: { ["c", "cpp", "wat", "js", "ts", "py", "swift"].contains($0.pathExtension.lowercased()) })
        }()

        let primary = BuildTarget(id: project.id.uuidString, name: project.name, kind: kind, entryURL: entryURL)
        availableTargets = [primary]
        selectedTarget = primary
        selectedConfiguration = config?.defaultConfiguration ?? .debug

        // Scan for any precompiled .app bundles inside workspace
        precompiledAppBundles = Self.discoverAppBundles(under: project.rootURL)
        loadHistory(for: project.rootURL)
        scanExistingProducts(for: project.rootURL)
    }

    public func startBuild(
        project: ZXProject,
        config: ZXProjectConfig?,
        indexedFiles: [URL],
        activeFileURL: URL? = nil,
        andRun: Bool = false,
        debuggerEngine: DebuggerEngine? = nil
    ) {
        cancelBuild()
        isBuilding = true
        phase = .analyze
        progress = 0.08
        logs.removeAll()
        diagnostics.removeAll()

        let buildConfig = selectedConfiguration
        let targetName = selectedTarget?.name ?? project.name
        let kind = config?.kind ?? project.kind

        currentTask = Task { [weak self] in
            guard let self else { return }
            let start = Date()
            self.appendLog("Starting \(buildConfig.rawValue) build for '\(targetName)' (\(kind.rawValue))")

            let availBytes = Int64(os_proc_available_memory())
            self.appendLog("Available app memory headroom: \(StorageManager.formattedBytes(availBytes))")

            if Task.isCancelled { self.finishCancelled(); return }

            // Phase 1: Analyze
            self.phase = .analyze
            self.progress = 0.22
            if let plist = indexedFiles.first(where: { $0.lastPathComponent == "Info.plist" && !$0.path.contains(".xcodeproj") }) {
                let (errs, warns) = PlistInspector.validateInfoPlist(at: plist)
                for e in errs {
                    self.diagnostics.append(Diagnostic(severity: .error, message: e, fileURL: plist, line: 1, source: "Info.plist"))
                }
                for w in warns {
                    self.diagnostics.append(Diagnostic(severity: .warning, message: w, fileURL: plist, line: 1, source: "Info.plist"))
                }
                self.appendLog("Validated Info.plist (\(errs.count) error(s), \(warns.count) warning(s))")
            }

            if Task.isCancelled { self.finishCancelled(); return }

            // Phase 2: Configure backend
            self.phase = .configure
            self.progress = 0.40
            let productsDir = project.rootURL.appendingPathComponent(".zxcode/build/Products/\(buildConfig.rawValue)", isDirectory: true)
            try? FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)

            let backend: any CompilerModule
            if let activeFileURL, let langMod = self.registry.module(for: SourceLanguage.detect(for: activeFileURL)) {
                backend = langMod
            } else {
                backend = self.registry.module(for: kind)
            }
            self.appendLog("Selected compiler backend: \(backend.info.name) [\(backend.info.version)]")

            if Task.isCancelled { self.finishCancelled(); return }

            // Phase 3: Compile
            self.phase = .compile
            self.progress = 0.65
            let entryFile = activeFileURL ?? self.selectedTarget?.entryURL
            let compileReq = CompilationRequest(
                projectRoot: project.rootURL,
                sourceFiles: indexedFiles,
                outputDirectory: productsDir,
                configuration: buildConfig,
                entryFile: entryFile
            )
            let compileOutput = await backend.compile(compileReq)
            for line in compileOutput.logs { self.appendLog(line) }
            self.diagnostics.append(contentsOf: compileOutput.diagnostics)

            if Task.isCancelled { self.finishCancelled(); return }

            // Phase 4: Collect Artifacts
            self.phase = .artifacts
            self.progress = 0.85
            var builtArtifacts: [BuildArtifact] = []
            for url in compileOutput.artifactURLs {
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
                builtArtifacts.append(BuildArtifact(
                    name: url.lastPathComponent,
                    url: url,
                    sizeBytes: size,
                    kind: url.pathExtension.uppercased()
                ))
            }
            self.artifacts = builtArtifacts
            self.precompiledAppBundles = Self.discoverAppBundles(under: project.rootURL)

            let durationMs = Int(Date().timeIntervalSince(start) * 1000)
            let errCount = self.diagnostics.filter { $0.severity == .error }.count
            let warnCount = self.diagnostics.filter { $0.severity == .warning }.count

            let record = BuildHistoryRecord(
                projectName: project.name,
                targetName: targetName,
                configuration: buildConfig,
                succeeded: compileOutput.success && errCount == 0,
                durationMs: durationMs,
                errorCount: errCount,
                warningCount: warnCount,
                artifactPaths: builtArtifacts.map(\.path)
            )
            self.history.insert(record, at: 0)
            self.saveHistory(for: project.rootURL)

            if compileOutput.success && errCount == 0 {
                self.phase = .complete
                self.progress = 1.0
                self.appendLog("Build succeeded in \(durationMs) ms (\(builtArtifacts.count) artifact(s)).", level: "SUCCESS")
                self.isBuilding = false

                if andRun, let runEntry = entryFile ?? indexedFiles.first {
                    await self.runTarget(
                        project: project,
                        entryFile: runEntry,
                        artifactURLs: compileOutput.artifactURLs,
                        backend: backend,
                        debuggerEngine: debuggerEngine
                    )
                }
            } else {
                self.phase = .failed
                self.progress = 1.0
                self.appendLog("Build failed with \(errCount) error(s), \(warnCount) warning(s).", level: "ERROR")
                self.isBuilding = false
            }
        }
    }

    public func runTarget(
        project: ZXProject,
        entryFile: URL,
        artifactURLs: [URL] = [],
        backend: (any CompilerModule)? = nil,
        debuggerEngine: DebuggerEngine? = nil
    ) async {
        let lang = SourceLanguage.detect(for: entryFile)
        let selectedBackend = backend ?? registry.module(for: lang) ?? registry.module(for: project.kind)
        appendLog("Running \(entryFile.lastPathComponent) via \(selectedBackend.info.name)...")
        debuggerEngine?.markRunning()

        let req = ExecutionRequest(
            projectRoot: project.rootURL,
            entryFile: entryFile,
            artifactURLs: artifactURLs.isEmpty ? artifacts.map(\.url) : artifactURLs
        )

        let output: ExecutionOutput
        if let pyMod = selectedBackend as? PythonRuntimeModule, let debuggerEngine {
            output = await pyMod.run(req, debuggerHook: debuggerEngine)
        } else {
            output = await selectedBackend.run(req)
        }

        debuggerEngine?.markStopped()
        if !output.stdout.isEmpty {
            for line in output.stdout.components(separatedBy: .newlines) where !line.isEmpty {
                debuggerEngine?.logRuntime(line, level: .stdout)
                appendLog("[OUT] \(line)")
            }
        }
        if !output.stderr.isEmpty {
            for line in output.stderr.components(separatedBy: .newlines) where !line.isEmpty {
                debuggerEngine?.logRuntime(line, level: .stderr)
                appendLog("[ERR] \(line)", level: "ERROR")
            }
        }
        if !output.diagnostics.isEmpty {
            diagnostics.append(contentsOf: output.diagnostics)
        }
        if !output.stackTrace.isEmpty {
            debuggerEngine?.recordStackTrace(output.stackTrace)
        }
        appendLog("Process exited with code \(output.exitCode) in \(output.durationMs) ms.", level: output.succeeded ? "SUCCESS" : "ERROR")
    }

    public func cancelBuild() {
        if let currentTask {
            currentTask.cancel()
            self.currentTask = nil
            finishCancelled()
        }
    }

    public func appendLog(_ message: String, level: String = "INFO") {
        logs.append(BuildLogEntry(level: level, message: message))
    }

    private func finishCancelled() {
        isBuilding = false
        phase = .cancelled
        progress = 0
        appendLog("Build cancelled by user.", level: "WARN")
    }

    private func scanExistingProducts(for rootURL: URL) {
        let productsRoot = rootURL.appendingPathComponent(".zxcode/build/Products", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(at: productsRoot, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else {
            artifacts = []
            return
        }
        var found: [BuildArtifact] = []
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  vals.isRegularFile == true else { continue }
            found.append(BuildArtifact(name: url.lastPathComponent, url: url, sizeBytes: Int64(vals.fileSize ?? 0), kind: url.pathExtension.uppercased()))
        }
        artifacts = found
    }

    private static func discoverAppBundles(under rootURL: URL) -> [URL] {
        var found: [URL] = []
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        for case let url as URL in enumerator {
            if url.pathExtension.lowercased() == "app" {
                found.append(url)
                enumerator.skipDescendants()
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    private func historyURL(for rootURL: URL) -> URL {
        rootURL.appendingPathComponent(".zxcode/build/history.json")
    }

    private func loadHistory(for rootURL: URL) {
        let url = historyURL(for: rootURL)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([BuildHistoryRecord].self, from: data) else {
            history = []
            return
        }
        history = decoded
    }

    private func saveHistory(for rootURL: URL) {
        let url = historyURL(for: rootURL)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Array(history.prefix(40))) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
