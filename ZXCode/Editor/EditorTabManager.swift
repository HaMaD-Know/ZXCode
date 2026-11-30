import Foundation

@MainActor
public final class EditorTabManager: ObservableObject {
    @Published public var tabs: [EditorTab] = []
    @Published public var activeTabID: UUID?
    @Published public var secondaryTabID: UUID?
    @Published public var isSplitEditorEnabled: Bool = false
    @Published public var isFindBarVisible: Bool = false
    @Published public var pendingGoToLine: Int?
    @Published public private(set) var activeSymbols: [CodeSymbol] = []
    @Published public private(set) var activeFoldRegions: [FoldRegion] = []

    private var navigationHistory: [(url: URL, line: Int)] = []
    private var historyIndex: Int = -1

    public init() {}

    public var activeTab: EditorTab? {
        guard let id = activeTabID else { return nil }
        return tabs.first { $0.id == id }
    }

    public var secondaryTab: EditorTab? {
        guard let id = secondaryTabID else { return nil }
        return tabs.first { $0.id == id }
    }

    public func openFile(at url: URL, line: Int? = nil, inSecondaryPane: Bool = false, projectManager: ProjectManager) throws {
        if let existing = tabs.first(where: { $0.fileURL.standardizedFileURL == url.standardizedFileURL }) {
            if inSecondaryPane {
                isSplitEditorEnabled = true
                secondaryTabID = existing.id
            } else {
                activeTabID = existing.id
            }
            if let line {
                pendingGoToLine = line
                updateCursor(for: existing.id, line: line, column: 1)
            }
            refreshSymbols(for: existing)
            pushHistory(url: url, line: line ?? existing.cursorLine)
            return
        }

        let content = try projectManager.readTextFile(at: url)
        let language = SourceLanguage.detect(for: url, content: content)
        let newTab = EditorTab(
            fileURL: url,
            language: language,
            content: content,
            isDirty: false,
            cursorLine: line ?? 1,
            cursorColumn: 1
        )
        tabs.append(newTab)
        if inSecondaryPane {
            isSplitEditorEnabled = true
            secondaryTabID = newTab.id
        } else {
            activeTabID = newTab.id
        }
        if let line {
            pendingGoToLine = line
        }
        refreshSymbols(for: newTab)
        pushHistory(url: url, line: line ?? 1)
    }

    public func updateContent(for tabID: UUID, newContent: String) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        if tabs[idx].content != newContent {
            tabs[idx].content = newContent
            tabs[idx].isDirty = true
            if tabID == activeTabID {
                refreshSymbols(for: tabs[idx])
            }
        }
    }

    public func updateCursor(for tabID: UUID, line: Int, column: Int) {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        tabs[idx].cursorLine = line
        tabs[idx].cursorColumn = column
    }

    public func saveTab(_ tabID: UUID, projectManager: ProjectManager) throws {
        guard let idx = tabs.firstIndex(where: { $0.id == tabID }) else { return }
        try projectManager.writeTextFile(tabs[idx].content, to: tabs[idx].fileURL)
        tabs[idx].isDirty = false
    }

    public func saveActiveTab(projectManager: ProjectManager) throws {
        guard let id = activeTabID else { return }
        try saveTab(id, projectManager: projectManager)
    }

    public func saveAllTabs(projectManager: ProjectManager) throws {
        for tab in tabs where tab.isDirty {
            try saveTab(tab.id, projectManager: projectManager)
        }
    }

    public func closeTab(_ tabID: UUID) {
        tabs.removeAll { $0.id == tabID }
        if activeTabID == tabID {
            activeTabID = tabs.last?.id
            if let active = activeTab {
                refreshSymbols(for: active)
            } else {
                activeSymbols = []
                activeFoldRegions = []
            }
        }
        if secondaryTabID == tabID {
            secondaryTabID = tabs.first(where: { $0.id != activeTabID })?.id
            if secondaryTabID == nil {
                isSplitEditorEnabled = false
            }
        }
    }

    public func closeAllTabs() {
        tabs.removeAll()
        activeTabID = nil
        secondaryTabID = nil
        isSplitEditorEnabled = false
        activeSymbols = []
        activeFoldRegions = []
    }

    public func reloadOpenFilesFromDisk(projectManager: ProjectManager) {
        for idx in tabs.indices {
            if let fresh = try? projectManager.readTextFile(at: tabs[idx].fileURL), !tabs[idx].isDirty {
                tabs[idx].content = fresh
            }
        }
        if let active = activeTab {
            refreshSymbols(for: active)
        }
    }

    public func refreshSymbols(for tab: EditorTab) {
        let source = tab.content
        let lang = tab.language
        let url = tab.fileURL
        activeSymbols = SymbolExtractor.extractSymbols(from: source, language: lang, fileURL: url)
        activeFoldRegions = SymbolExtractor.detectFoldRegions(in: source, language: lang)
    }

    public var canGoBack: Bool { historyIndex > 0 }
    public var canGoForward: Bool { historyIndex >= 0 && historyIndex < navigationHistory.count - 1 }

    public func goBack(projectManager: ProjectManager) {
        guard canGoBack else { return }
        historyIndex -= 1
        let item = navigationHistory[historyIndex]
        try? openFile(at: item.url, line: item.line, projectManager: projectManager)
    }

    public func goForward(projectManager: ProjectManager) {
        guard canGoForward else { return }
        historyIndex += 1
        let item = navigationHistory[historyIndex]
        try? openFile(at: item.url, line: item.line, projectManager: projectManager)
    }

    private func pushHistory(url: URL, line: Int) {
        let entry = (url: url.standardizedFileURL, line: line)
        if historyIndex >= 0 && historyIndex < navigationHistory.count {
            let current = navigationHistory[historyIndex]
            if current.url == entry.url && current.line == entry.line { return }
        }
        if historyIndex < navigationHistory.count - 1 {
            navigationHistory = Array(navigationHistory.prefix(historyIndex + 1))
        }
        navigationHistory.append(entry)
        historyIndex = navigationHistory.count - 1
    }
}
