import Foundation
import SwiftUI

public enum AppSheetRoute: String, Identifiable {
    case newProject
    case ipaBuilder
    case aiAssistant
    case gitManager
    case assetBrowser
    case compilerManager
    case settings
    case about
    case quickOpen

    public var id: String { rawValue }
}

@MainActor
public final class AppState: ObservableObject {
    public let themeManager = ThemeManager()
    public let storageManager = StorageManager.shared
    public let projectManager: ProjectManager
    public let tabManager = EditorTabManager()
    public let compilerRegistry = CompilerRegistry.shared
    public let buildEngine: BuildEngine
    public let shellEngine: LocalShellEngine
    public let ipaBuilder: IPABuilderEngine
    public let aiController = AIAgentController()
    public let debuggerEngine = DebuggerEngine()
    public let assetManager = AssetManagerEngine()
    public let gitService = GitService()

    // Workspace layout state
    @Published public var showNavigator = true
    @Published public var showInspector = true
    @Published public var showBottomPanel = true
    @Published public var navigatorWidth: CGFloat = 270
    @Published public var inspectorWidth: CGFloat = 290
    @Published public var bottomPanelHeight: CGFloat = 230
    @Published public var selectedNavigatorTab: NavigatorTab = .project
    @Published public var selectedInspectorTab: InspectorTab = .fileInfo
    @Published public var selectedBottomTab: BottomPanelTab = .buildOutput

    @Published public var activeSheet: AppSheetRoute?
    @Published public var alertErrorMessage: String?

    public init() {
        self.projectManager = ProjectManager(storage: storageManager)
        self.buildEngine = BuildEngine(registry: compilerRegistry)
        self.shellEngine = LocalShellEngine(workspaceRoot: storageManager.projectsDirectory, registry: compilerRegistry)
        self.ipaBuilder = IPABuilderEngine(storage: storageManager)
    }

    public func openProject(_ project: ZXProject) {
        do {
            try projectManager.openProject(project)
            tabManager.closeAllTabs()
            syncEnginesWithActiveProject()

            if let entry = projectManager.activeConfig?.entryFile, !entry.isEmpty {
                let entryURL = project.rootURL.appendingPathComponent(entry)
                if FileManager.default.fileExists(atPath: entryURL.path) {
                    try? tabManager.openFile(at: entryURL, projectManager: projectManager)
                }
            } else if let firstSource = projectManager.allIndexedFiles.first(where: {
                ["swift", "c", "cpp", "py", "js", "ts", "wat", "md"].contains($0.pathExtension.lowercased())
            }) {
                try? tabManager.openFile(at: firstSource, projectManager: projectManager)
            }
        } catch {
            alertErrorMessage = error.localizedDescription
        }
    }

    public func syncEnginesWithActiveProject() {
        let project = projectManager.activeProject
        buildEngine.refreshTargets(
            for: project,
            config: projectManager.activeConfig,
            indexedFiles: projectManager.allIndexedFiles
        )
        if let root = project?.rootURL {
            shellEngine.setWorkspaceRoot(root)
        }
        assetManager.scanAssets(in: project?.rootURL, indexedFiles: projectManager.allIndexedFiles)
        gitService.refresh(at: project?.rootURL)
    }

    public func triggerBuild(andRun: Bool) {
        guard let project = projectManager.activeProject else { return }
        try? tabManager.saveAllTabs(projectManager: projectManager)
        showBottomPanel = true
        selectedBottomTab = andRun && project.kind.supportsLocalExecution ? .debugConsole : .buildOutput
        buildEngine.startBuild(
            project: project,
            config: projectManager.activeConfig,
            indexedFiles: projectManager.allIndexedFiles,
            activeFileURL: tabManager.activeTab?.fileURL,
            andRun: andRun,
            debuggerEngine: debuggerEngine
        )
    }

    public func closeProjectToWelcome() {
        try? tabManager.saveAllTabs(projectManager: projectManager)
        tabManager.closeAllTabs()
        projectManager.activeProject = nil
        storageManager.endAllSecurityScopedAccess()
    }
}
