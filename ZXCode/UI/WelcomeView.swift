import SwiftUI
import UniformTypeIdentifiers

public struct WelcomeView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var storage: StorageManager

    @State private var showFolderImporter = false
    @State private var showZipImporter = false

    public init() {}

    public var body: some View {
        let p = theme.palette
        HStack(spacing: 0) {
            // Left Hero Pane
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16)
                            .fill(
                                LinearGradient(
                                    colors: [p.accent, Color.indigo],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 64, height: 64)
                        Text("ZX")
                            .font(.system(size: 26, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("ZXCode")
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(p.primaryText)
                        Text("Local-First Native IDE & IPA Builder for iPadOS (ARM64)")
                            .font(.subheadline)
                            .foregroundStyle(p.secondaryText)
                    }
                }
                .padding(.top, 12)

                VStack(spacing: 10) {
                    welcomeActionButton(
                        title: "Create New Project...",
                        subtitle: "iOS SwiftUI, UIKit, C99->WASM, C++, WAT, JS/TS, Python",
                        icon: "plus.square.fill",
                        tint: p.accent
                    ) {
                        appState.activeSheet = .newProject
                    }

                    welcomeActionButton(
                        title: "Open Folder or Xcode Project...",
                        subtitle: "Browse iPadOS Files (.xcodeproj, .xcworkspace, source folders)",
                        icon: "folder.fill",
                        tint: .teal
                    ) {
                        showFolderImporter = true
                    }

                    welcomeActionButton(
                        title: "Import Project ZIP Archive...",
                        subtitle: "Safe Zip-Slip-protected extraction into local workspace",
                        icon: "doc.zipper",
                        tint: .orange
                    ) {
                        showZipImporter = true
                    }

                    welcomeActionButton(
                        title: "ZXCode IPA Builder",
                        subtitle: "Inspect .app bundles and package unsigned IPAs locally",
                        icon: "shippingbox.fill",
                        tint: .purple
                    ) {
                        appState.activeSheet = .ipaBuilder
                    }
                }

                Spacer()

                HStack(spacing: 12) {
                    Button {
                        appState.activeSheet = .compilerManager
                    } label: {
                        Label("Compilers", systemImage: "cpu")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        appState.activeSheet = .settings
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        appState.activeSheet = .about
                    } label: {
                        Label("About", systemImage: "info.circle")
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Text("\(storage.summary.projectCount) Projects · \(StorageManager.formattedBytes(storage.summary.availableDeviceBytes)) free")
                        .font(.caption)
                        .foregroundStyle(p.secondaryText)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(p.editorBackground)

            Divider().overlay(p.border)

            // Right Recent Projects Pane
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Recent Projects")
                        .font(.headline)
                        .foregroundStyle(p.primaryText)
                    Spacer()
                    Picker("", selection: $theme.themeMode) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }

                if projectManager.recentProjects.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "hammer.circle")
                            .font(.system(size: 44))
                            .foregroundStyle(p.secondaryText.opacity(0.6))
                        Text("No Recent Projects")
                            .font(.headline)
                            .foregroundStyle(p.primaryText)
                        Text("Create a template project or import an existing folder or ZIP archive to begin offline development.")
                            .font(.caption)
                            .foregroundStyle(p.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(projectManager.recentProjects) { project in
                            Button {
                                appState.openProject(project)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: project.kind.iconName)
                                        .font(.title3)
                                        .foregroundStyle(p.accent)
                                        .frame(width: 30)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(project.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(p.primaryText)
                                        Text(project.kind.rawValue)
                                            .font(.caption2)
                                            .foregroundStyle(p.secondaryText)
                                        Text(project.rootPath)
                                            .font(.caption2)
                                            .foregroundStyle(p.secondaryText.opacity(0.75))
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Open") { appState.openProject(project) }
                                Button("Duplicate") {
                                    _ = try? projectManager.duplicateProject(project)
                                }
                                Divider()
                                Button("Remove from Recents", role: .destructive) {
                                    try? projectManager.deleteProject(project, removeFilesFromDisk: false)
                                }
                                Button("Delete Project Files", role: .destructive) {
                                    try? projectManager.deleteProject(project, removeFilesFromDisk: true)
                                }
                            }
                        }
                        .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .padding(24)
            .frame(width: 360)
            .background(p.sidebarBackground)
        }
        .fileImporter(isPresented: $showFolderImporter, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                do {
                    let proj = try projectManager.openProject(at: url, copyIntoWorkspace: false)
                    appState.openProject(proj)
                } catch {
                    appState.alertErrorMessage = error.localizedDescription
                }
            }
        }
        .fileImporter(isPresented: $showZipImporter, allowedContentTypes: [.zip], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                do {
                    let proj = try projectManager.importZipArchive(at: url)
                    appState.openProject(proj)
                } catch {
                    appState.alertErrorMessage = error.localizedDescription
                }
            }
        }
    }

    private func welcomeActionButton(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        let p = theme.palette
        return Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(p.primaryText)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(p.secondaryText)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(p.secondaryText)
            }
            .padding(14)
            .background(p.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
    }
}
