import SwiftUI

public struct InspectorSidebarView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var buildEngine: BuildEngine
    @EnvironmentObject var assetManager: AssetManagerEngine

    @State private var editBundleID = ""
    @State private var editVersion = ""
    @State private var editDeploymentTarget = "18.0"

    public init() {}

    public var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ForEach(InspectorTab.allCases) { tab in
                    Button {
                        appState.selectedInspectorTab = tab
                    } label: {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 13))
                            .foregroundStyle(appState.selectedInspectorTab == tab ? p.accent : p.secondaryText)
                            .frame(maxWidth: .infinity, minHeight: 26)
                            .background(appState.selectedInspectorTab == tab ? p.accent.opacity(0.14) : .clear)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .help(tab.rawValue)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(p.toolbarBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(p.border), alignment: .bottom)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch appState.selectedInspectorTab {
                    case .fileInfo: fileInfoSection
                    case .projectSettings: projectSettingsSection
                    case .buildSettings: buildSettingsSection
                    case .assetProperties: assetPropertiesSection
                    case .quickHelp: quickHelpSection
                    }
                }
                .padding(12)
            }
        }
        .background(p.sidebarBackground)
        .onAppear { syncEditableFields() }
        .onChange(of: projectManager.activeProject?.id) { _, _ in syncEditableFields() }
    }

    private var fileInfoSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Identity & Type")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.secondaryText)
            if let tab = tabManager.activeTab {
                let attrs = try? FileManager.default.attributesOfItem(atPath: tab.fileURL.path)
                let size = (attrs?[.size] as? Int64) ?? 0
                let lines = tab.content.components(separatedBy: .newlines).count

                infoRow("Name", tab.title)
                infoRow("Language", tab.language.rawValue)
                infoRow("Encoding", "UTF-8")
                infoRow("Lines", "\(lines)")
                infoRow("Size", StorageManager.formattedBytes(size))
                infoRow("Path", tab.fileURL.path)

                Divider()
                Text("Editor Options")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.palette.secondaryText)
                Toggle("Word Wrap", isOn: $theme.wordWrap).font(.caption)
                Toggle("Auto-Close Pairs", isOn: $theme.autoClosePairs).font(.caption)
            } else {
                Text("Select a file to inspect its metadata.")
                    .font(.caption)
                    .foregroundStyle(theme.palette.secondaryText)
            }
        }
    }

    private var projectSettingsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("iOS & Project Configuration")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.secondaryText)

            if let meta = projectManager.appMetadata {
                Group {
                    Text("Bundle Identifier").font(.caption2).foregroundStyle(.secondary)
                    TextField("com.example.app", text: $editBundleID)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    Text("Marketing Version").font(.caption2).foregroundStyle(.secondary)
                    TextField("1.0", text: $editVersion)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    Text("Minimum OS Version").font(.caption2).foregroundStyle(.secondary)
                    TextField("18.0", text: $editDeploymentTarget)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption)

                    Button("Save Info.plist Changes") {
                        if let plistURL = projectManager.infoPlistURL {
                            try? PlistInspector.updateInfoPlist(at: plistURL, key: "CFBundleIdentifier", value: editBundleID)
                            try? PlistInspector.updateInfoPlist(at: plistURL, key: "CFBundleShortVersionString", value: editVersion)
                            try? PlistInspector.updateInfoPlist(at: plistURL, key: "MinimumOSVersion", value: editDeploymentTarget)
                            projectManager.inspectXcodeAndPlistMetadata()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Divider()
                infoRow("Executable", meta.executableName)
                infoRow("Build", meta.buildNumber)
                infoRow("Package Type", meta.packageType)
            }

            if let xp = projectManager.xcodeSummary {
                Divider()
                Text("Xcode Project (\(xp.projectName))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(theme.palette.secondaryText)
                ForEach(xp.targets) { t in
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Target: \(t.name)").font(.caption.weight(.semibold))
                        if let bid = t.bundleIdentifier { infoRow("Bundle ID", bid) }
                        if let dt = t.deploymentTarget { infoRow("iOS Target", dt) }
                        if let sw = t.swiftVersion { infoRow("Swift", sw) }
                        if let ent = t.entitlementsPath { infoRow("Entitlements", ent) }
                        if !t.frameworks.isEmpty { infoRow("Frameworks", t.frameworks.joined(separator: ", ")) }
                    }
                    .padding(8)
                    .background(theme.palette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                if !xp.packages.isEmpty {
                    Text("Swift Package Dependencies").font(.caption.weight(.semibold))
                    ForEach(xp.packages) { pkg in
                        infoRow(pkg.name, pkg.requirement)
                    }
                }
            }
        }
    }

    private var buildSettingsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Build Configuration")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.secondaryText)

            Picker("Mode", selection: $buildEngine.selectedConfiguration) {
                ForEach(BuildConfiguration.allCases) { cfg in
                    Text(cfg.rawValue).tag(cfg)
                }
            }
            .pickerStyle(.segmented)

            if let cfg = projectManager.activeConfig {
                infoRow("Project Kind", cfg.kind.rawValue)
                infoRow("Entry File", cfg.entryFile.isEmpty ? "Auto-detected" : cfg.entryFile)
                infoRow("Target Arch", "arm64 (iPadOS)")
            }

            Divider()
            Text("iOS SDK Notice")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.warningColor)
            Text("C/WASM, C++, JavaScript, TypeScript, and Python run locally on iPad. Native SwiftUI/UIKit linking against Apple's proprietary iOS SDK requires macOS Xcode.")
                .font(.caption2)
                .foregroundStyle(theme.palette.secondaryText)
        }
    }

    private var assetPropertiesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Workspace Assets (\(assetManager.assets.count))")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.secondaryText)
            ForEach(assetManager.assets.prefix(20)) { asset in
                VStack(alignment: .leading, spacing: 2) {
                    Text(asset.name).font(.caption.weight(.semibold))
                    Text("\(asset.kind.rawValue) · \(asset.detailSummary)")
                        .font(.caption2)
                        .foregroundStyle(theme.palette.secondaryText)
                }
            }
        }
    }

    private var quickHelpSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Quick Help & Symbols")
                .font(.caption.weight(.bold))
                .foregroundStyle(theme.palette.secondaryText)
            if let tab = tabManager.activeTab {
                if let firstSym = tabManager.activeSymbols.first {
                    Text(LanguageDefinition.quickHelpSummary(for: firstSym.name, language: tab.language))
                        .font(.caption)
                } else {
                    Text(LanguageDefinition.quickHelpSummary(for: tab.language.rawValue, language: tab.language))
                        .font(.caption)
                }
            }
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption2).foregroundStyle(theme.palette.secondaryText)
            Text(value.isEmpty ? "—" : value)
                .font(.caption.monospaced())
                .foregroundStyle(theme.palette.primaryText)
                .textSelection(.enabled)
        }
    }

    private func syncEditableFields() {
        if let meta = projectManager.appMetadata {
            editBundleID = meta.bundleIdentifier
            editVersion = meta.version
            editDeploymentTarget = meta.minimumOSVersion.isEmpty ? "18.0" : meta.minimumOSVersion
        }
    }
}
