import Foundation

@MainActor
public final class DebuggerEngine: ObservableObject, PythonDebuggerHook {
    @Published public private(set) var state: DebugSessionState = .idle
    @Published public var breakpoints: [Breakpoint] = []
    @Published public private(set) var pausedFileURL: URL?
    @Published public private(set) var pausedLine: Int?
    @Published public private(set) var stackFrames: [DebugStackFrame] = []
    @Published public private(set) var variables: [DebugVariable] = []
    @Published public private(set) var runtimeLogs: [RuntimeLogEntry] = []
    @Published public private(set) var crashReports: [CrashReportSummary] = []

    private var stepMode = false
    private var resumeContinuation: CheckedContinuation<Bool, Never>?

    public init() {}

    public func toggleBreakpoint(fileURL: URL, line: Int) {
        let path = fileURL.standardizedFileURL.path
        if let idx = breakpoints.firstIndex(where: { $0.filePath == path && $0.line == line }) {
            breakpoints.remove(at: idx)
        } else {
            breakpoints.append(Breakpoint(filePath: path, line: line))
        }
    }

    public func breakpointLines(for fileURL: URL) -> Set<Int> {
        let path = fileURL.standardizedFileURL.path
        return Set(breakpoints.filter { $0.filePath == path && $0.isEnabled }.map(\.line))
    }

    public func markRunning() {
        state = .running
        stepMode = false
        pausedFileURL = nil
        pausedLine = nil
        stackFrames = []
        variables = []
    }

    public func markStopped() {
        state = .idle
        stepMode = false
        pausedFileURL = nil
        pausedLine = nil
        resumeContinuation?.resume(returning: false)
        resumeContinuation = nil
    }

    public func continueExecution() {
        stepMode = false
        state = .running
        resumeContinuation?.resume(returning: true)
        resumeContinuation = nil
    }

    public func stepOver() {
        stepMode = true
        state = .running
        resumeContinuation?.resume(returning: true)
        resumeContinuation = nil
    }

    public func stopDebugging() {
        stepMode = false
        state = .idle
        resumeContinuation?.resume(returning: false)
        resumeContinuation = nil
    }

    public func logRuntime(_ message: String, level: RuntimeLogLevel = .stdout) {
        runtimeLogs.append(RuntimeLogEntry(level: level, message: message))
        if runtimeLogs.count > 2000 {
            runtimeLogs.removeFirst(500)
        }
    }

    public func clearRuntimeLogs() {
        runtimeLogs.removeAll()
    }

    public func recordStackTrace(_ lines: [String]) {
        stackFrames = lines.enumerated().map { idx, text in
            DebugStackFrame(index: idx, functionName: text, fileName: "", line: 0)
        }
    }

    // MARK: - PythonDebuggerHook (Real Breakpoint & Variable Pause)

    public nonisolated func onStatement(snapshot: PythonDebugSnapshot) async -> Bool {
        await MainActor.run {
            let path = snapshot.fileURL.standardizedFileURL.path
            let hitBP = breakpoints.contains { $0.isEnabled && $0.filePath == path && $0.line == snapshot.line }
            guard hitBP || stepMode else {
                return true
            }
            return nil as Bool?
        } ?? true

        // If we need to pause, enter continuation on MainActor
        return await withCheckedContinuation { continuation in
            Task { @MainActor [weak self] in
                guard let self else {
                    continuation.resume(returning: false)
                    return
                }
                let path = snapshot.fileURL.standardizedFileURL.path
                let hitBP = self.breakpoints.contains { $0.isEnabled && $0.filePath == path && $0.line == snapshot.line }
                guard hitBP || self.stepMode else {
                    continuation.resume(returning: true)
                    return
                }

                self.state = .paused
                self.pausedFileURL = snapshot.fileURL
                self.pausedLine = snapshot.line
                self.stackFrames = snapshot.frames.enumerated().map { idx, f in
                    DebugStackFrame(index: idx, functionName: f.functionName, fileName: f.fileName, line: f.line)
                }
                self.variables = snapshot.variables.map {
                    DebugVariable(name: $0.name, typeName: $0.typeName, value: $0.valueDescription)
                }
                self.logRuntime("Paused at \(snapshot.fileURL.lastPathComponent):\(snapshot.line)", level: .system)
                self.resumeContinuation = continuation
            }
        }
    }

    // MARK: - Crash Report Inspection (.ips / .crash)

    public func importCrashReport(at url: URL) throws {
        let raw = try String(contentsOf: url, encoding: .utf8)
        let summary = Self.parseCrashReport(raw: raw, fileName: url.lastPathComponent)
        crashReports.insert(summary, at: 0)
    }

    public static func parseCrashReport(raw: String, fileName: String) -> CrashReportSummary {
        // Apple JSON .ips reports often have a header JSON line followed by body JSON
        let lines = raw.components(separatedBy: .newlines)
        if lines.count >= 2,
           let bodyData = lines.dropFirst().joined(separator: "\n").data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
            let proc = (json["procName"] as? String) ?? "Unknown Process"
            let exc = (json["exception"] as? [String: Any])?["type"] as? String ?? "Unknown Exception"
            let term = ((json["termination"] as? [String: Any])?["indicator"] as? String) ?? "N/A"
            var frames: [String] = []
            if let threads = json["threads"] as? [[String: Any]],
               let crashed = threads.first(where: { ($0["triggered"] as? Bool) == true }),
               let rawFrames = crashed["frames"] as? [[String: Any]] {
                for (i, f) in rawFrames.prefix(15).enumerated() {
                    let sym = (f["symbol"] as? String) ?? "0x\(f["imageOffset"] ?? 0)"
                    frames.append("#\(i) \(sym)")
                }
            }
            return CrashReportSummary(
                fileName: fileName,
                processName: proc,
                exceptionType: exc,
                terminationReason: term,
                crashedThreadFrames: frames,
                rawPreview: String(raw.prefix(4000))
            )
        }

        // Classic .crash text log fallback
        let procLine = lines.first { $0.hasPrefix("Process:") } ?? "Process: Unknown"
        let excLine = lines.first { $0.hasPrefix("Exception Type:") } ?? "Exception Type: Unknown"
        let frameLines = lines.filter { $0.trimmingCharacters(in: .whitespaces).first?.isNumber == true && $0.contains("0x") }.prefix(15).map { String($0) }
        return CrashReportSummary(
            fileName: fileName,
            processName: procLine.replacingOccurrences(of: "Process:", with: "").trimmingCharacters(in: .whitespaces),
            exceptionType: excLine.replacingOccurrences(of: "Exception Type:", with: "").trimmingCharacters(in: .whitespaces),
            terminationReason: "See raw log",
            crashedThreadFrames: frameLines,
            rawPreview: String(raw.prefix(4000))
        )
    }
}
