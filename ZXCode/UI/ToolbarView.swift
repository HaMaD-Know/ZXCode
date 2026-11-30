import SwiftUI

public struct ToolbarView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var buildEngine: BuildEngine

    public init() {}

    public var body: some View {
        let p = theme.palette
        HStack(spacing: 10) {
            // Back to Welcome / Project menu
            Menu {
                Button("Welcome Screen...", systemImage: "house") {
                    appState.closeProjectToWelcome()
                }
                Button("New Project...", systemImage: "plus.square") {
                    appState.activeSheet = .newProject
                }
                Divider()
                ForEach(projectManager.recentProjects.prefix(8)) { proj in
                    Button(proj.name) {
                        appState.openProject(proj)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: projectManager.activeProject?.kind.iconName ?? "hammer")
                        .foregroundStyle(p.accent)
                    Text(projectManager.activeProject?.name ?? "ZXCode")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.primaryText)
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(p.secondaryText)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(p.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            // Build & Run Controls
            HStack(spacing: 4) {
                Button {
                    appState.triggerBuild(andRun: false)
                } label: {
                    Image(systemName: "hammer.fill")
                        .frame(width: 28, height: 26)
                }
                .help("Build (Cmd+B)")
                .disabled(buildEngine.isBuilding)

                Button {
                    appState.triggerBuild(andRun: true)
                } label: {
                    Image(systemName: "play.fill")
                        .foregroundStyle(p.successColor)
                        .frame(width: 28, height: 26)
                }
                .help("Build & Run (Cmd+R)")
                .disabled(buildEngine.isBuilding)

                Button {
                    buildEngine.cancelBuild()
                    appState.debuggerEngine.stopDebugging()
                } label: {
                    Image(systemName: "stop.fill")
                        .foregroundStyle(buildEngine.isBuilding ? p.errorColor : p.secondaryText)
                        .frame(width: 28, height: 26)
                }
                .help("Stop (Cmd+.)")
                .disabled(!buildEngine.isBuilding && appState.debuggerEngine.state == .idle)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            // Target + Configuration Selector
            Menu {
                ForEach(buildEngine.availableTargets) { target in
                    Button(target.name) {
                        buildEngine.selectedTarget = target
                    }
                }
                Divider()
                Picker("Configuration", selection: $buildEngine.selectedConfiguration) {
                    ForEach(BuildConfiguration.allCases) { cfg in
                        Text(cfg.rawValue).tag(cfg)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "ipad.landscape")
                        .font(.caption)
                    Text("\(buildEngine.selectedTarget?.name ?? "Target") · \(buildEngine.selectedConfiguration.rawValue)")
                        .font(.caption.weight(.medium))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(p.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(p.primaryText)
            }

            // Center Status Capsule (Xcode-style)
            HStack(spacing: 8) {
                if buildEngine.isBuilding {
                    ProgressView()
                        .controlSize(.small)
                    Text(buildEngine.phase.rawValue)
                        .font(.caption)
                        .foregroundStyle(p.primaryText)
                } else {
                    Image(systemName: statusIcon)
                        .foregroundStyle(statusColor(p))
                        .font(.caption)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(p.primaryText)
                        .lineLimit(1)
                }
                if let tab = tabManager.activeTab {
                    Text("· \(tab.title) (Ln \(tab.cursorLine), Col \(tab.cursorColumn))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(p.secondaryText)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: 420)
            .background(p.editorBackground)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(p.border, lineWidth: 1))

            Spacer()

            // Quick Feature Buttons
            HStack(spacing: 6) {
                Button {
                    appState.activeSheet = .ipaBuilder
                } label: {
                    Label("IPA Builder", systemImage: "shippingbox")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appState.activeSheet = .aiAssistant
                } label: {
                    Image(systemName: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("AI Coding Assistant")

                Button {
                    appState.activeSheet = .gitManager
                } label: {
                    Image(systemName: "arrow.triangle.branch")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Git Manager")

                Button {
                    appState.activeSheet = .assetBrowser
                } label: {
                    Image(systemName: "photo.on.rectangle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Asset Browser")

                Button {
                    appState.activeSheet = .settings
                } label: {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Settings")
            }

            Divider().frame(height: 20)

            // Panel Toggles
            HStack(spacing: 4) {
                Button {
                    appState.showNavigator.toggle()
                } label: {
                    Image(systemName: "sidebar.left")
                        .foregroundStyle(appState.showNavigator ? p.accent : p.secondaryText)
                }
                Button {
                    appState.showBottomPanel.toggle()
                } label: {
                    Image(systemName: "rectangle.bottomthird.inset.filled")
                        .foregroundStyle(appState.showBottomPanel ? p.accent : p.secondaryText)
                }
                Button {
                    appState.showInspector.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                        .foregroundStyle(appState.showInspector ? p.accent : p.secondaryText)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(p.toolbarBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(p.border), alignment: .bottom)
    }

    private var statusIcon: String {
        let errCount = buildEngine.diagnostics.filter { $0.severity == .error }.count
        if errCount > 0 { return "xmark.circle.fill" }
        if buildEngine.phase == .complete { return "checkmark.circle.fill" }
        return "circle.fill"
    }

    private func statusColor(_ p: IDEThemePalette) -> Color {
        let errCount = buildEngine.diagnostics.filter { $0.severity == .error }.count
        if errCount > 0 { return p.errorColor }
        if buildEngine.phase == .complete { return p.successColor }
        return p.accent
    }

    private var statusText: String {
        let errCount = buildEngine.diagnostics.filter { $0.severity == .error }.count
        if errCount > 0 { return "\(errCount) error(s)" }
        return buildEngine.phase.rawValue
    }
}
