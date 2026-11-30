import SwiftUI

@main
struct ZXCodeApp: App {
    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            RootContentView()
                .environmentObject(appState)
                .environmentObject(appState.themeManager)
                .environmentObject(appState.projectManager)
                .environmentObject(appState.tabManager)
                .environmentObject(appState.buildEngine)
                .environmentObject(appState.ipaBuilder)
                .environmentObject(appState.aiController)
                .environmentObject(appState.debuggerEngine)
                .environmentObject(appState.assetManager)
                .environmentObject(appState.gitService)
                .environmentObject(appState.shellEngine)
                .environmentObject(appState.storageManager)
                .preferredColorScheme(appState.themeManager.colorScheme)
                .onOpenURL { url in
                    handleIncomingURL(url)
                }
        }
        .commands {
            ZXCodeCommands()
        }
    }

    private func handleIncomingURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            if let proj = try? appState.projectManager.importZipArchive(at: url) {
                appState.openProject(proj)
            }
        } else if ext == "app" {
            _ = try? appState.ipaBuilder.inspectAppBundle(at: url)
            appState.activeSheet = .ipaBuilder
        } else {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let proj = try? appState.projectManager.openProject(at: url) {
                    appState.openProject(proj)
                }
            }
        }
    }
}

struct RootContentView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager

    var body: some View {
        Group {
            if projectManager.activeProject != nil {
                WorkspaceView()
            } else {
                WelcomeView()
            }
        }
        .background(theme.palette.windowBackground)
        .sheet(item: $appState.activeSheet) { route in
            sheetView(for: route)
                .preferredColorScheme(theme.colorScheme)
        }
        .alert("ZXCode", isPresented: Binding(
            get: { appState.alertErrorMessage != nil },
            set: { if !$0 { appState.alertErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(appState.alertErrorMessage ?? "")
        }
    }

    @ViewBuilder
    private func sheetView(for route: AppSheetRoute) -> some View {
        switch route {
        case .newProject:
            ProjectCreationSheet()
        case .ipaBuilder:
            IPABuilderView()
        case .aiAssistant:
            AIAssistantView()
        case .gitManager:
            GitManagerView()
        case .assetBrowser:
            AssetBrowserView()
        case .compilerManager:
            CompilerManagerView()
        case .settings:
            SettingsView()
        case .about:
            AboutView()
        case .quickOpen:
            QuickOpenSheet()
        }
    }
}
