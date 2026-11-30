import SwiftUI
import UniformTypeIdentifiers

public struct BottomPanelView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var buildEngine: BuildEngine
    @EnvironmentObject var debuggerEngine: DebuggerEngine
    @EnvironmentObject var shellEngine: LocalShellEngine
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var projectManager: ProjectManager

    @State private var shellInput = ""
    @State private var showCrashImporter = false

    public init() {}

    public var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(BottomPanelTab.allCases) { tab in
                    Button {
                        appState.selectedBottomTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.iconName)
                            Text(tab.rawValue)
                            if tab == .errors && !buildEngine.diagnostics.isEmpty {
                                Text("\(buildEngine.diagnostics.count)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5)
                                    .background(p.errorColor.opacity(0.25))
                                    .clipShape(Capsule())
                            }
                        }
                        .font(.caption.weight(appState.selectedBottomTab == tab ? .semibold : .regular))
                        .foregroundStyle(appState.selectedBottomTab == tab ? p.accent : p.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(appState.selectedBottomTab == tab ? p.accent.opacity(0.14) : .clear)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if appState.selectedBottomTab == .debugConsole {
                    debugControls(p)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(p.toolbarBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(p.border), alignment: .bottom)

            Group {
                switch appState.selectedBottomTab {
                case .buildOutput: buildOutputPane(p)
                case .errors: errorConsolePane(p)
                case .debugConsole: debugConsolePane(p)
                case .terminal: terminalPane(p)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(p.editorBackground)
        .fileImporter(isPresented: $showCrashImporter, allowedContentTypes: [.json, .plainText, .log]) { result in
            if case .success(let urls) = result, let url = urls.first {
                try? debuggerEngine.importCrashReport(at: url)
            }
        }
    }

    private func buildOutputPane(_ p: IDEThemePalette) -> some View {
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(buildEngine.logs) { entry in
                            Text("[\(entry.level)] \(entry.message)")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(entry.level == "ERROR" ? p.errorColor : (entry.level == "SUCCESS" ? p.successColor : p.primaryText))
                                .textSelection(.enabled)
                                .id(entry.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: buildEngine.logs.count) { _, _ in
                    if let last = buildEngine.logs.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }

            Divider().overlay(p.border)

            VStack(alignment: .leading, spacing: 6) {
                Text("Build History")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                List(buildEngine.history) { rec in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Image(systemName: rec.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(rec.succeeded ? p.successColor : p.errorColor)
                            Text("\(rec.targetName) (\(rec.configuration.rawValue))")
                                .font(.caption.weight(.medium))
                        }
                        Text("\(rec.durationMs) ms · \(rec.errorCount) err")
                            .font(.caption2)
                            .foregroundStyle(p.secondaryText)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(8)
            .frame(width: 240)
        }
    }

    private func errorConsolePane(_ p: IDEThemePalette) -> some View {
        List(buildEngine.diagnostics) { diag in
            Button {
                if let url = diag.fileURL {
                    try? tabManager.openFile(at: url, line: diag.line, projectManager: projectManager)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(diag.severity == .error ? p.errorColor : p.warningColor)
                    Text("\(diag.fileURL?.lastPathComponent ?? diag.source):\(diag.line):\(diag.column)")
                        .font(.caption.monospaced())
                        .foregroundStyle(p.accent)
                    Text(diag.message)
                        .font(.caption)
                        .foregroundStyle(p.primaryText)
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func debugControls(_ p: IDEThemePalette) -> some View {
        HStack(spacing: 6) {
            Text(debuggerEngine.state.rawValue)
                .font(.caption2)
                .foregroundStyle(debuggerEngine.state == .paused ? p.warningColor : p.secondaryText)

            Button { debuggerEngine.continueExecution() } label: { Image(systemName: "play.fill") }
                .disabled(debuggerEngine.state != .paused)
                .help("Continue")

            Button { debuggerEngine.stepOver() } label: { Image(systemName: "arrow.uturn.right") }
                .disabled(debuggerEngine.state != .paused)
                .help("Step Over")

            Button { debuggerEngine.stopDebugging() } label: { Image(systemName: "stop.fill") }
                .disabled(debuggerEngine.state == .idle)

            Button("Crash Log...") { showCrashImporter = true }
                .buttonStyle(.bordered)
                .controlSize(.mini)

            Button("Clear") { debuggerEngine.clearRuntimeLogs() }
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .buttonStyle(.borderless)
    }

    private func debugConsolePane(_ p: IDEThemePalette) -> some View {
        HStack(spacing: 0) {
            // Variables & Stack Trace
            VStack(alignment: .leading, spacing: 6) {
                Text("Variables (\(debuggerEngine.variables.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                List(debuggerEngine.variables) { v in
                    HStack {
                        Text(v.name).font(.caption.monospaced()).foregroundStyle(p.accent)
                        Text(v.typeName).font(.caption2).foregroundStyle(p.secondaryText)
                        Spacer()
                        Text(v.value).font(.caption.monospaced()).lineLimit(1)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)

                Divider()
                Text("Call Stack (\(debuggerEngine.stackFrames.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                List(debuggerEngine.stackFrames) { frame in
                    Text("#\(frame.index) \(frame.functionName) \(frame.fileName.isEmpty ? "" : "(\(frame.fileName):\(frame.line))")")
                        .font(.caption2.monospaced())
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(8)
            .frame(width: 280)

            Divider().overlay(p.border)

            // Runtime Output + Crash Reports
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if !debuggerEngine.crashReports.isEmpty {
                        ForEach(debuggerEngine.crashReports) { report in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Crash Report: \(report.fileName) — \(report.processName) [\(report.exceptionType)]")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(p.errorColor)
                                ForEach(report.crashedThreadFrames, id: \.self) { frame in
                                    Text(frame).font(.caption2.monospaced()).foregroundStyle(p.secondaryText)
                                }
                            }
                            .padding(8)
                            .background(p.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    ForEach(debuggerEngine.runtimeLogs) { log in
                        Text(log.message)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(log.level == .stderr ? p.errorColor : (log.level == .system ? p.accent : p.primaryText))
                            .textSelection(.enabled)
                    }
                }
                .padding(10)
            }
        }
    }

    private func terminalPane(_ p: IDEThemePalette) -> some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(shellEngine.transcript.enumerated()), id: \.offset) { idx, line in
                            Text(line)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(line.hasPrefix("$ ") ? p.accent : p.primaryText)
                                .textSelection(.enabled)
                                .id(idx)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: shellEngine.transcript.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }

            Divider().overlay(p.border)

            HStack(spacing: 8) {
                Text("zxshell >")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(p.accent)
                TextField("Type command (help, ls, cc main.c, py main.py, wasm out.wasm)...", text: $shellInput)
                    .font(.system(.caption, design: .monospaced))
                    .textFieldStyle(.plain)
                    .autocapitalization(.none)
                    .disableAutocorrection(true)
                    .onSubmit {
                        let cmd = shellInput
                        shellInput = ""
                        Task {
                            await shellEngine.execute(cmd)
                            projectManager.reloadProjectTree()
                        }
                    }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(p.toolbarBackground)
        }
    }
}
