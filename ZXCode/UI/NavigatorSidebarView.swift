import SwiftUI
import UniformTypeIdentifiers

public struct NavigatorSidebarView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var buildEngine: BuildEngine
    @EnvironmentObject var assetManager: AssetManagerEngine
    @EnvironmentObject var gitService: GitService
    @EnvironmentObject var ipaBuilder: IPABuilderEngine

    @State private var searchQuery = ""
    @State private var searchRegex = false
    @State private var searchMatches: [WorkspaceSearchMatch] = []
    @State private var newItemParentURL: URL?
    @State private var newItemName = ""
    @State private var creatingDirectory = false
    @State private var showNewItemPrompt = false
    @State private var renameTargetURL: URL?
    @State private var renameText = ""
    @State private var showRenamePrompt = false
    @State private var testResults: [(name: String, passed: Bool, detail: String)] = []

    public init() {}

    public var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            // 9-Tab Xcode Navigator Icon Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(NavigatorTab.allCases) { tab in
                        Button {
                            appState.selectedNavigatorTab = tab
                        } label: {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 13))
                                .foregroundStyle(appState.selectedNavigatorTab == tab ? p.accent : p.secondaryText)
                                .frame(width: 26, height: 26)
                                .background(appState.selectedNavigatorTab == tab ? p.accent.opacity(0.14) : .clear)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                        .help(tab.rawValue)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
            }
            .background(p.toolbarBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(p.border), alignment: .bottom)

            // Active Navigator Body
            Group {
                switch appState.selectedNavigatorTab {
                case .project: projectNavigator(p)
                case .search: searchNavigator(p)
                case .symbols: symbolsNavigator(p)
                case .issues: issuesNavigator(p)
                case .tests: testsNavigator(p)
                case .assets: assetsNavigator(p)
                case .git: gitNavigator(p)
                case .products: productsNavigator(p)
                case .compilers: compilersNavigator(p)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(p.sidebarBackground)
        .alert(creatingDirectory ? "New Folder" : "New File", isPresented: $showNewItemPrompt) {
            TextField("Name", text: $newItemName)
            Button("Create") {
                if let parent = newItemParentURL ?? projectManager.activeProject?.rootURL, !newItemName.isEmpty {
                    do {
                        if creatingDirectory {
                            _ = try projectManager.createDirectory(named: newItemName, in: parent)
                        } else {
                            let url = try projectManager.createFile(named: newItemName, in: parent)
                            try? tabManager.openFile(at: url, projectManager: projectManager)
                        }
                        appState.syncEnginesWithActiveProject()
                    } catch {
                        appState.alertErrorMessage = error.localizedDescription
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Item", isPresented: $showRenamePrompt) {
            TextField("New Name", text: $renameText)
            Button("Rename") {
                if let target = renameTargetURL, !renameText.isEmpty {
                    _ = try? projectManager.renameItem(at: target, to: renameText)
                    appState.syncEnginesWithActiveProject()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func projectNavigator(_ p: IDEThemePalette) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Project Files")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                Spacer()
                Button {
                    newItemParentURL = projectManager.activeProject?.rootURL
                    creatingDirectory = false
                    newItemName = ""
                    showNewItemPrompt = true
                } label: { Image(systemName: "doc.badge.plus") }
                Button {
                    newItemParentURL = projectManager.activeProject?.rootURL
                    creatingDirectory = true
                    newItemName = ""
                    showNewItemPrompt = true
                } label: { Image(systemName: "folder.badge.plus") }
                Button {
                    projectManager.reloadProjectTree()
                    appState.syncEnginesWithActiveProject()
                } label: { Image(systemName: "arrow.clockwise") }
            }
            .font(.caption)
            .buttonStyle(.borderless)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            if let root = projectManager.rootNode {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        FileTreeNodeRow(
                            node: root,
                            depth: 0,
                            palette: p,
                            activeURL: tabManager.activeTab?.fileURL,
                            onSelectFile: { url in
                                if url.pathExtension.lowercased() == "app" {
                                    _ = try? ipaBuilder.inspectAppBundle(at: url)
                                    appState.activeSheet = .ipaBuilder
                                } else {
                                    try? tabManager.openFile(at: url, projectManager: projectManager)
                                }
                            },
                            onExpandDirectory: { node in
                                projectManager.loadChildrenIfNeeded(for: node)
                            },
                            onNewFile: { dir in
                                newItemParentURL = dir; creatingDirectory = false; newItemName = ""; showNewItemPrompt = true
                            },
                            onNewFolder: { dir in
                                newItemParentURL = dir; creatingDirectory = true; newItemName = ""; showNewItemPrompt = true
                            },
                            onRename: { url in
                                renameTargetURL = url; renameText = url.lastPathComponent; showRenamePrompt = true
                            },
                            onDelete: { url in
                                try? projectManager.deleteItem(at: url)
                                appState.syncEnginesWithActiveProject()
                            }
                        )
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private func searchNavigator(_ p: IDEThemePalette) -> some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Search workspace...", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runSearch() }
                Toggle(".*", isOn: $searchRegex)
                    .toggleStyle(.button)
                    .controlSize(.small)
                Button("Go") { runSearch() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(8)

            List(searchMatches) { match in
                Button {
                    try? tabManager.openFile(at: match.fileURL, line: match.line, projectManager: projectManager)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(match.relativePath):\(match.line)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(p.accent)
                        Text(match.preview)
                            .font(.caption2.monospaced())
                            .foregroundStyle(p.primaryText)
                            .lineLimit(1)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func symbolsNavigator(_ p: IDEThemePalette) -> some View {
        List(tabManager.activeSymbols) { sym in
            Button {
                if let url = sym.fileURL {
                    try? tabManager.openFile(at: url, line: sym.line, projectManager: projectManager)
                } else {
                    tabManager.pendingGoToLine = sym.line
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: sym.kind.iconName)
                        .foregroundStyle(p.accent)
                    VStack(alignment: .leading) {
                        Text(sym.name).font(.caption.weight(.semibold)).foregroundStyle(p.primaryText)
                        Text("\(sym.kind.rawValue) · Line \(sym.line)").font(.caption2).foregroundStyle(p.secondaryText)
                    }
                }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func issuesNavigator(_ p: IDEThemePalette) -> some View {
        Group {
            if buildEngine.diagnostics.isEmpty {
                ContentUnavailableView("No Issues", systemImage: "checkmark.seal", description: Text("Build succeeded or no diagnostics yet."))
            } else {
                List(buildEngine.diagnostics) { diag in
                    Button {
                        if let url = diag.fileURL {
                            try? tabManager.openFile(at: url, line: diag.line, projectManager: projectManager)
                        }
                    } label: {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: diag.severity == .error ? "xmark.octagon.fill" : (diag.severity == .warning ? "exclamationmark.triangle.fill" : "info.circle.fill"))
                                .foregroundStyle(diag.severity == .error ? p.errorColor : (diag.severity == .warning ? p.warningColor : p.accent))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(diag.message).font(.caption).foregroundStyle(p.primaryText)
                                Text("\(diag.fileURL?.lastPathComponent ?? diag.source):\(diag.line)")
                                    .font(.caption2).foregroundStyle(p.secondaryText)
                            }
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func testsNavigator(_ p: IDEThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Project & Engine Tests")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                Spacer()
                Button("Run All") {
                    Task {
                        await appState.compilerRegistry.runAllSelfTests()
                        testResults = appState.compilerRegistry.allModules.map { mod in
                            let res = appState.compilerRegistry.selfTestResults[mod.info.id] ?? (false, "Pending")
                            return (mod.info.name, res.passed, res.summary)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(8)

            List {
                ForEach(testResults, id: \.name) { item in
                    HStack(spacing: 8) {
                        Image(systemName: item.passed ? "checkmark.diamond.fill" : "xmark.diamond.fill")
                            .foregroundStyle(item.passed ? p.successColor : p.errorColor)
                        VStack(alignment: .leading) {
                            Text(item.name).font(.caption.weight(.semibold))
                            Text(item.detail).font(.caption2).foregroundStyle(p.secondaryText)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func assetsNavigator(_ p: IDEThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(assetManager.assets.count) Asset(s)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                Spacer()
                Button("Open Browser") { appState.activeSheet = .assetBrowser }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            .padding(8)

            List(assetManager.assets) { asset in
                HStack(spacing: 8) {
                    Image(systemName: asset.kind.iconName).foregroundStyle(p.accent)
                    VStack(alignment: .leading) {
                        Text(asset.name).font(.caption.weight(.semibold))
                        Text(asset.detailSummary).font(.caption2).foregroundStyle(p.secondaryText)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func gitNavigator(_ p: IDEThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(gitService.isRepository ? "Branch: \(gitService.currentBranchName)" : "Not a Git Repo")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                Spacer()
                Button("Git Manager") { appState.activeSheet = .gitManager }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            .padding(8)

            if !gitService.isRepository, let root = projectManager.activeProject?.rootURL {
                Button("Initialize Git Repository") {
                    try? gitService.initRepository(at: root)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal, 8)
            } else {
                List(gitService.statusItems) { item in
                    HStack {
                        Text(item.path).font(.caption).lineLimit(1)
                        Spacer()
                        Text(item.statusLabel).font(.caption2).foregroundStyle(item.isStaged ? p.successColor : p.warningColor)
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func productsNavigator(_ p: IDEThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Build Products & .app Bundles")
                .font(.caption.weight(.semibold))
                .foregroundStyle(p.secondaryText)
                .padding([.horizontal, .top], 8)

            List {
                if !buildEngine.precompiledAppBundles.isEmpty {
                    Section("Detected .app Bundles") {
                        ForEach(buildEngine.precompiledAppBundles, id: \.self) { appURL in
                            Button {
                                _ = try? ipaBuilder.inspectAppBundle(at: appURL)
                                appState.activeSheet = .ipaBuilder
                            } label: {
                                Label(appURL.lastPathComponent, systemImage: "shippingbox.fill")
                                    .font(.caption)
                            }
                        }
                    }
                }
                Section("Compiled Artifacts") {
                    ForEach(buildEngine.artifacts) { art in
                        HStack {
                            Image(systemName: "doc.fill").foregroundStyle(p.accent)
                            VStack(alignment: .leading) {
                                Text(art.name).font(.caption.weight(.medium))
                                Text("\(art.kind) · \(StorageManager.formattedBytes(art.sizeBytes))").font(.caption2).foregroundStyle(p.secondaryText)
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func compilersNavigator(_ p: IDEThemePalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Compiler Modules")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(p.secondaryText)
                Spacer()
                Button("Details") { appState.activeSheet = .compilerManager }
                    .buttonStyle(.bordered).controlSize(.small)
            }
            .padding(8)

            List(appState.compilerRegistry.allInfos) { mod in
                VStack(alignment: .leading, spacing: 2) {
                    Text(mod.name).font(.caption.weight(.semibold)).foregroundStyle(p.primaryText)
                    Text(mod.executionMode).font(.caption2).foregroundStyle(p.secondaryText)
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    private func runSearch() {
        Task {
            searchMatches = await projectManager.searchWorkspace(query: searchQuery, isRegex: searchRegex)
        }
    }
}

private struct FileTreeNodeRow: View {
    let node: FileNode
    let depth: Int
    let palette: IDEThemePalette
    let activeURL: URL?
    let onSelectFile: (URL) -> Void
    let onExpandDirectory: (FileNode) -> Void
    let onNewFile: (URL) -> Void
    let onNewFolder: (URL) -> Void
    let onRename: (URL) -> Void
    let onDelete: (URL) -> Void

    @State private var isExpanded: Bool = false

    init(
        node: FileNode,
        depth: Int,
        palette: IDEThemePalette,
        activeURL: URL?,
        onSelectFile: @escaping (URL) -> Void,
        onExpandDirectory: @escaping (FileNode) -> Void,
        onNewFile: @escaping (URL) -> Void,
        onNewFolder: @escaping (URL) -> Void,
        onRename: @escaping (URL) -> Void,
        onDelete: @escaping (URL) -> Void
    ) {
        self.node = node
        self.depth = depth
        self.palette = palette
        self.activeURL = activeURL
        self.onSelectFile = onSelectFile
        self.onExpandDirectory = onExpandDirectory
        self.onNewFile = onNewFile
        self.onNewFolder = onNewFolder
        self.onRename = onRename
        self.onDelete = onDelete
        self._isExpanded = State(initialValue: depth == 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            let isSelected = activeURL?.standardizedFileURL == node.url.standardizedFileURL
            Button {
                if node.isDirectory && node.url.pathExtension.lowercased() != "app" {
                    onExpandDirectory(node)
                    isExpanded.toggle()
                } else {
                    onSelectFile(node.url)
                }
            } label: {
                HStack(spacing: 6) {
                    if node.isDirectory && node.url.pathExtension.lowercased() != "app" {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 12)
                    } else {
                        Spacer().frame(width: 12)
                    }
                    Image(systemName: iconForNode)
                        .font(.caption)
                        .foregroundStyle(node.isDirectory ? palette.accent : palette.secondaryText)
                    Text(node.name)
                        .font(.caption)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.leading, CGFloat(8 + depth * 14))
                .padding(.trailing, 8)
                .padding(.vertical, 4)
                .background(isSelected ? palette.accent.opacity(0.22) : .clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if node.isDirectory {
                    Button("New File...") { onNewFile(node.url) }
                    Button("New Folder...") { onNewFolder(node.url) }
                }
                if depth > 0 {
                    Button("Rename...") { onRename(node.url) }
                    Button("Delete", role: .destructive) { onDelete(node.url) }
                }
            }

            if isExpanded, let children = node.children {
                ForEach(children) { child in
                    FileTreeNodeRow(
                        node: child,
                        depth: depth + 1,
                        palette: palette,
                        activeURL: activeURL,
                        onSelectFile: onSelectFile,
                        onExpandDirectory: onExpandDirectory,
                        onNewFile: onNewFile,
                        onNewFolder: onNewFolder,
                        onRename: onRename,
                        onDelete: onDelete
                    )
                }
            }
        }
    }

    private var iconForNode: String {
        let ext = node.url.pathExtension.lowercased()
        if ext == "xcodeproj" { return "hammer.circle.fill" }
        if ext == "xcassets" { return "photo.stack.fill" }
        if ext == "app" { return "shippingbox.fill" }
        if node.isDirectory { return "folder.fill" }
        switch ext {
        case "swift": return "swift"
        case "plist", "entitlements": return "list.bullet.rectangle"
        case "c", "cpp", "h": return "doc.text"
        case "py", "js", "ts", "wat": return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }
}
