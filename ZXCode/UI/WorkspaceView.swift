import SwiftUI

public struct WorkspaceView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var buildEngine: BuildEngine
    @EnvironmentObject var debuggerEngine: DebuggerEngine

    public init() {}

    public var body: some View {
        let p = theme.palette
        VStack(spacing: 0) {
            ToolbarView()

            HStack(spacing: 0) {
                if appState.showNavigator {
                    NavigatorSidebarView()
                        .frame(width: appState.navigatorWidth)
                    verticalResizeHandle { delta in
                        appState.navigatorWidth = max(210, min(420, appState.navigatorWidth + delta))
                    }
                }

                VStack(spacing: 0) {
                    editorArea(palette: p)

                    if appState.showBottomPanel {
                        horizontalResizeHandle { delta in
                            appState.bottomPanelHeight = max(140, min(460, appState.bottomPanelHeight - delta))
                        }
                        BottomPanelView()
                            .frame(height: appState.bottomPanelHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if appState.showInspector {
                    verticalResizeHandle { delta in
                        appState.inspectorWidth = max(220, min(430, appState.inspectorWidth - delta))
                    }
                    InspectorSidebarView()
                        .frame(width: appState.inspectorWidth)
                }
            }
        }
        .background(p.windowBackground)
        .focusedSceneValue(\.ideActions, buildCommandActions())
    }

    @ViewBuilder
    private func editorArea(palette p: IDEThemePalette) -> some View {
        VStack(spacing: 0) {
            // Tab Bar
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(tabManager.tabs) { tab in
                            let isActive = tabManager.activeTabID == tab.id
                            HStack(spacing: 6) {
                                Text(tab.title)
                                    .font(.caption.weight(isActive ? .semibold : .regular))
                                    .foregroundStyle(isActive ? p.primaryText : p.secondaryText)
                                if tab.isDirty {
                                    Circle()
                                        .fill(p.accent)
                                        .frame(width: 6, height: 6)
                                }
                                Button {
                                    tabManager.closeTab(tab.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(p.secondaryText)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(isActive ? p.editorBackground : p.toolbarBackground)
                            .overlay(
                                Rectangle()
                                    .frame(height: 2)
                                    .foregroundStyle(isActive ? p.accent : .clear),
                                alignment: .top
                            )
                            .onTapGesture {
                                tabManager.activeTabID = tab.id
                                tabManager.refreshSymbols(for: tab)
                            }
                        }
                    }
                }

                Spacer()

                HStack(spacing: 8) {
                    Button { tabManager.goBack(projectManager: projectManager) } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!tabManager.canGoBack)

                    Button { tabManager.goForward(projectManager: projectManager) } label: {
                        Image(systemName: "chevron.right")
                    }
                    .disabled(!tabManager.canGoForward)

                    Button {
                        tabManager.isFindBarVisible.toggle()
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }

                    Button {
                        tabManager.isSplitEditorEnabled.toggle()
                        if tabManager.isSplitEditorEnabled && tabManager.secondaryTabID == nil {
                            tabManager.secondaryTabID = tabManager.tabs.first(where: { $0.id != tabManager.activeTabID })?.id ?? tabManager.activeTabID
                        }
                    } label: {
                        Image(systemName: "rectangle.split.2x1")
                            .foregroundStyle(tabManager.isSplitEditorEnabled ? p.accent : p.secondaryText)
                    }
                    .help("Toggle Split Editor")

                    Button {
                        try? tabManager.saveActiveTab(projectManager: projectManager)
                    } label: {
                        Image(systemName: "square.and.arrow.down")
                    }
                    .disabled(!(tabManager.activeTab?.isDirty ?? false))
                    .help("Save Active File (Cmd+S)")
                }
                .font(.caption)
                .buttonStyle(.borderless)
                .padding(.horizontal, 10)
            }
            .frame(height: 32)
            .background(p.toolbarBackground)
            .overlay(Rectangle().frame(height: 1).foregroundStyle(p.border), alignment: .bottom)

            // Editor Content (Single or Split)
            if let active = tabManager.activeTab {
                HStack(spacing: 0) {
                    editorPane(for: active, isPrimary: true)

                    if tabManager.isSplitEditorEnabled, let secondary = tabManager.secondaryTab {
                        Rectangle()
                            .fill(p.border)
                            .frame(width: 1)
                        editorPane(for: secondary, isPrimary: false)
                    }
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 42))
                        .foregroundStyle(p.secondaryText.opacity(0.5))
                    Text("No Editor Open")
                        .font(.headline)
                        .foregroundStyle(p.primaryText)
                    Text("Select a file from the Navigator or press Cmd+P to Quick Open.")
                        .font(.caption)
                        .foregroundStyle(p.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.editorBackground)
            }
        }
    }

    private func editorPane(for tab: EditorTab, isPrimary: Bool) -> some View {
        let binding = Binding<String>(
            get: { tabManager.tabs.first(where: { $0.id == tab.id })?.content ?? tab.content },
            set: { tabManager.updateContent(for: tab.id, newContent: $0) }
        )
        let fileDiags = buildEngine.diagnostics.filter {
            $0.fileURL?.standardizedFileURL == tab.fileURL.standardizedFileURL
        }
        return CodeEditorContainerView(
            text: binding,
            fileURL: tab.fileURL,
            language: tab.language,
            palette: theme.palette,
            font: theme.editorUIFont,
            tabWidth: theme.tabWidth,
            wordWrap: theme.wordWrap,
            autoClosePairs: theme.autoClosePairs,
            diagnostics: fileDiags,
            breakpoints: debuggerEngine.breakpointLines(for: tab.fileURL),
            foldRegions: isPrimary ? tabManager.activeFoldRegions : SymbolExtractor.detectFoldRegions(in: tab.content, language: tab.language),
            workspaceSymbols: tabManager.activeSymbols,
            isFindVisible: isPrimary ? $tabManager.isFindBarVisible : .constant(false),
            goToLine: isPrimary ? $tabManager.pendingGoToLine : .constant(nil),
            onToggleBreakpoint: { line in
                debuggerEngine.toggleBreakpoint(fileURL: tab.fileURL, line: line)
            },
            onCursorChange: { line, col in
                tabManager.updateCursor(for: tab.id, line: line, column: col)
            }
        )
    }

    private func verticalResizeHandle(onDrag: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(theme.palette.border)
            .frame(width: 4)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in onDrag(value.translation.width) }
            )
    }

    private func horizontalResizeHandle(onDrag: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(theme.palette.border)
            .frame(height: 4)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in onDrag(value.translation.height) }
            )
    }

    private func buildCommandActions() -> IDECommandActions {
        var actions = IDECommandActions()
        actions.build = { appState.triggerBuild(andRun: false) }
        actions.run = { appState.triggerBuild(andRun: true) }
        actions.stop = { buildEngine.cancelBuild(); debuggerEngine.stopDebugging() }
        actions.save = { try? tabManager.saveActiveTab(projectManager: projectManager) }
        actions.closeTab = { if let id = tabManager.activeTabID { tabManager.closeTab(id) } }
        actions.findInFile = { tabManager.isFindBarVisible.toggle() }
        actions.findInWorkspace = { appState.showNavigator = true; appState.selectedNavigatorTab = .search }
        actions.quickOpen = { appState.activeSheet = .quickOpen }
        actions.newFile = {
            if let root = projectManager.activeProject?.rootURL {
                let url = try? projectManager.createFile(named: "Untitled-\(Int.random(in: 10...99)).swift", in: root, initialContent: "// New File\n")
                if let url { try? tabManager.openFile(at: url, projectManager: projectManager) }
            }
        }
        actions.toggleNavigator = { appState.showNavigator.toggle() }
        actions.toggleInspector = { appState.showInspector.toggle() }
        actions.toggleBottomPanel = { appState.showBottomPanel.toggle() }
        actions.openIPABuilder = { appState.activeSheet = .ipaBuilder }
        return actions
    }
}

public struct QuickOpenSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @State private var query = ""

    public init() {}

    private var filteredFiles: [URL] {
        if query.isEmpty { return Array(projectManager.allIndexedFiles.prefix(40)) }
        return projectManager.allIndexedFiles.filter {
            $0.lastPathComponent.localizedCaseInsensitiveContains(query)
        }.prefix(40).map { $0 }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("Type file name to open...", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .padding()
                List(filteredFiles, id: \.self) { url in
                    Button {
                        try? tabManager.openFile(at: url, projectManager: projectManager)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(url.lastPathComponent).font(.subheadline.weight(.medium))
                            Text(url.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle("Quick Open (Cmd+P)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .frame(minWidth: 500, minHeight: 420)
    }
}
