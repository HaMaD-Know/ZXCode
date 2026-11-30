import Foundation

public struct WorkspaceSearchMatch: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let fileURL: URL
    public let relativePath: String
    public let line: Int
    public let preview: String
}

@MainActor
public final class ProjectManager: ObservableObject {
    @Published public private(set) var recentProjects: [ZXProject] = []
    @Published public var activeProject: ZXProject?
    @Published public var activeConfig: ZXProjectConfig?
    @Published public private(set) var rootNode: FileNode?
    @Published public private(set) var xcodeSummary: XcodeProjectSummary?
    @Published public private(set) var workspaceSummary: XcodeWorkspaceSummary?
    @Published public private(set) var infoPlistURL: URL?
    @Published public private(set) var appMetadata: IOSAppMetadata?
    @Published public private(set) var allIndexedFiles: [URL] = []

    private let storage: StorageManager
    private let recentsURL: URL
    private let skippedDirectoryNames: Set<String> = [".git", ".build", "DerivedData", "node_modules", ".zxcode"]

    public init(storage: StorageManager = .shared) {
        self.storage = storage
        self.recentsURL = storage.projectsDirectory.appendingPathComponent(".zxcode_recent_projects.json")
        loadRecentProjects()
    }

    // MARK: - Project Creation, Opening, Importing

    @discardableResult
    public func createProject(
        name: String,
        kind: ProjectKind,
        bundleIdentifier: String = "com.example.app",
        organizationName: String = "Developer",
        deploymentTarget: String = "18.0"
    ) throws -> ZXProject {
        let folderName = uniqueFolderName(base: name)
        let projectRoot = storage.projectsDirectory.appendingPathComponent(folderName, isDirectory: true)
        let config = try ProjectTemplates.createProject(
            name: name,
            kind: kind,
            bundleIdentifier: bundleIdentifier,
            organizationName: organizationName,
            deploymentTarget: deploymentTarget,
            at: projectRoot
        )
        let project = ZXProject(name: name, rootURL: projectRoot, kind: kind)
        try openProject(project, configOverride: config)
        return project
    }

    public func openProject(at folderURL: URL, copyIntoWorkspace: Bool = false) throws -> ZXProject {
        let didScope = storage.beginSecurityScopedAccess(url: folderURL)
        let targetURL: URL
        var bookmark: Data? = nil

        if copyIntoWorkspace {
            let folderName = uniqueFolderName(base: folderURL.lastPathComponent)
            targetURL = storage.projectsDirectory.appendingPathComponent(folderName, isDirectory: true)
            try FileManager.default.copyItem(at: folderURL, to: targetURL)
            if didScope {
                folderURL.stopAccessingSecurityScopedResource()
            }
        } else {
            targetURL = folderURL
            bookmark = storage.createBookmark(for: folderURL)
        }

        let detectedConfig = detectOrLoadConfig(at: targetURL)
        let project = ZXProject(
            name: detectedConfig.name,
            rootURL: targetURL,
            kind: detectedConfig.kind,
            securityBookmarkData: bookmark
        )
        try openProject(project, configOverride: detectedConfig)
        return project
    }

    public func importZipArchive(at zipURL: URL, projectName: String? = nil) throws -> ZXProject {
        let scoped = storage.beginSecurityScopedAccess(url: zipURL)
        defer {
            if scoped { zipURL.stopAccessingSecurityScopedResource() }
        }

        let baseName = projectName ?? zipURL.deletingPathExtension().lastPathComponent
        let destFolder = storage.projectsDirectory.appendingPathComponent(uniqueFolderName(base: baseName), isDirectory: true)
        _ = try SafeZipArchive.extract(zipURL: zipURL, to: destFolder)

        // If archive wrapped everything inside a single top-level folder, use it cleanly
        let fm = FileManager.default
        let topEntries = (try? fm.contentsOfDirectory(at: destFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        var projectRoot = destFolder
        if topEntries.count == 1,
           let only = topEntries.first,
           (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
           only.pathExtension != "xcodeproj",
           only.pathExtension != "xcworkspace" {
            projectRoot = only
        }

        return try openProject(at: projectRoot, copyIntoWorkspace: false)
    }

    public func openProject(_ project: ZXProject, configOverride: ZXProjectConfig? = nil) throws {
        var resolvedURL = project.rootURL
        if let bookmark = project.securityBookmarkData, let resolved = storage.resolveBookmark(bookmark) {
            resolvedURL = resolved
        } else {
            _ = storage.beginSecurityScopedAccess(url: resolvedURL)
        }

        guard FileManager.default.fileExists(atPath: resolvedURL.path) else {
            throw NSError(domain: "ZXCode.ProjectManager", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "Project directory does not exist at \(resolvedURL.path)"
            ])
        }

        var updated = project
        updated.lastOpenedAt = Date()
        let config = configOverride ?? detectOrLoadConfig(at: resolvedURL)
        activeProject = updated
        activeConfig = config
        recordRecent(updated)
        reloadProjectTree()
        inspectXcodeAndPlistMetadata()
        storage.refreshSummary()
    }

    public func duplicateProject(_ project: ZXProject) throws -> ZXProject {
        let newName = "\(project.name) Copy"
        let destURL = storage.projectsDirectory.appendingPathComponent(uniqueFolderName(base: newName), isDirectory: true)
        try FileManager.default.copyItem(at: project.rootURL, to: destURL)
        let copy = ZXProject(name: newName, rootURL: destURL, kind: project.kind)
        recordRecent(copy)
        storage.refreshSummary()
        return copy
    }

    public func exportProjectAsZip(_ project: ZXProject, to destinationURL: URL? = nil) throws -> URL {
        let target = destinationURL ?? storage.tempBuildDirectory.appendingPathComponent("\(project.name).zip")
        try SafeZipArchive.createArchive(from: project.rootURL, to: target, shouldKeepParent: true)
        return target
    }

    public func deleteProject(_ project: ZXProject, removeFilesFromDisk: Bool) throws {
        recentProjects.removeAll { $0.id == project.id || $0.rootPath == project.rootPath }
        saveRecentProjects()
        if activeProject?.id == project.id {
            activeProject = nil
            activeConfig = nil
            rootNode = nil
            allIndexedFiles = []
            xcodeSummary = nil
            workspaceSummary = nil
            infoPlistURL = nil
            appMetadata = nil
        }
        if removeFilesFromDisk && FileManager.default.fileExists(atPath: project.rootURL.path) {
            try FileManager.default.removeItem(at: project.rootURL)
        }
        storage.refreshSummary()
    }

    public func saveActiveConfig() throws {
        guard let project = activeProject, let config = activeConfig else { return }
        let url = project.rootURL.appendingPathComponent("zxcode.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(config)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - File Tree & Indexing (M2 Memory-Aware Lazy Loading)

    public func reloadProjectTree() {
        guard let project = activeProject else {
            rootNode = nil
            allIndexedFiles = []
            return
        }
        let root = buildNode(at: project.rootURL, depth: 0, maxInitialDepth: 2)
        rootNode = root
        indexFilesLazily(under: project.rootURL)
    }

    public func loadChildrenIfNeeded(for node: FileNode) {
        guard node.isDirectory, !node.isLoaded else { return }
        node.children = fetchChildNodes(in: node.url, depth: 0, maxDepth: 1)
        node.isLoaded = true
        objectWillChange.send()
    }

    private func buildNode(at url: URL, depth: Int, maxInitialDepth: Int) -> FileNode {
        let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        if !isDir {
            return FileNode(url: url, isDirectory: false, children: nil, isLoaded: true)
        }
        if depth >= maxInitialDepth {
            return FileNode(url: url, isDirectory: true, children: nil, isLoaded: false)
        }
        let children = fetchChildNodes(in: url, depth: depth, maxDepth: maxInitialDepth)
        return FileNode(url: url, isDirectory: true, children: children, isLoaded: true)
    }

    private func fetchChildNodes(in dirURL: URL, depth: Int, maxDepth: Int) -> [FileNode] {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: []
        ) else { return [] }

        return contents
            .filter { url in
                let name = url.lastPathComponent
                if name == ".DS_Store" { return false }
                if skippedDirectoryNames.contains(name) && name != ".zxcode" { return true }
                return true
            }
            .sorted { lhs, rhs in
                let lDir = (try? lhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                let rDir = (try? rhs.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if lDir != rDir { return lDir && !rDir }
                return lhs.lastPathComponent.localizedStandardCompare(rhs.lastPathComponent) == .orderedAscending
            }
            .map { buildNode(at: $0, depth: depth + 1, maxInitialDepth: maxDepth) }
    }

    private func indexFilesLazily(under rootURL: URL) {
        var collected: [URL] = []
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsPackageDescendants]
        ) else {
            allIndexedFiles = []
            return
        }

        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir && skippedDirectoryNames.contains(name) {
                enumerator.skipDescendants()
                continue
            }
            if !isDir && name != ".DS_Store" {
                collected.append(url)
            }
        }
        allIndexedFiles = collected.sorted { $0.path < $1.path }
    }

    // MARK: - File CRUD

    @discardableResult
    public func createFile(named name: String, in directoryURL: URL, initialContent: String = "") throws -> URL {
        let target = directoryURL.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try initialContent.write(to: target, atomically: true, encoding: .utf8)
        reloadProjectTree()
        return target
    }

    @discardableResult
    public func createDirectory(named name: String, in parentURL: URL) throws -> URL {
        let target = parentURL.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        reloadProjectTree()
        return target
    }

    @discardableResult
    public func renameItem(at url: URL, to newName: String) throws -> URL {
        let dest = url.deletingLastPathComponent().appendingPathComponent(newName)
        try FileManager.default.moveItem(at: url, to: dest)
        reloadProjectTree()
        return dest
    }

    @discardableResult
    public func moveItem(at url: URL, toDirectory destDir: URL) throws -> URL {
        let dest = destDir.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: dest)
        reloadProjectTree()
        return dest
    }

    public func deleteItem(at url: URL) throws {
        try FileManager.default.removeItem(at: url)
        reloadProjectTree()
    }

    public func readTextFile(at url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if let str = String(data: data, encoding: .utf8) {
            return str
        }
        if let latin = String(data: data, encoding: .isoLatin1) {
            return latin
        }
        throw NSError(domain: "ZXCode.FileIO", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Binary or unsupported text encoding for \(url.lastPathComponent)."
        ])
    }

    public func writeTextFile(_ content: String, to url: URL) throws {
        try content.write(to: url, atomically: true, encoding: .utf8)
        if url.lastPathComponent == "Info.plist" {
            inspectXcodeAndPlistMetadata()
        }
    }

    // MARK: - Workspace Search

    public func searchWorkspace(query: String, isRegex: Bool = false, caseSensitive: Bool = false, maxResults: Int = 250) async -> [WorkspaceSearchMatch] {
        guard !query.isEmpty, let root = activeProject?.rootURL else { return [] }
        let files = allIndexedFiles
        return await Task.detached(priority: .userInitiated) {
            var matches: [WorkspaceSearchMatch] = []
            let regex: NSRegularExpression?
            if isRegex {
                var opts: NSRegularExpression.Options = []
                if !caseSensitive { opts.insert(.caseInsensitive) }
                regex = try? NSRegularExpression(pattern: query, options: opts)
            } else {
                regex = nil
            }

            let textExtensions: Set<String> = [
                "swift", "m", "mm", "h", "hpp", "c", "cpp", "cc", "js", "mjs", "ts", "tsx", "jsx",
                "py", "html", "htm", "css", "scss", "json", "xml", "plist", "entitlements",
                "yml", "yaml", "lua", "rs", "kt", "kts", "wat", "md", "txt", "sh", "pbxproj"
            ]

            for fileURL in files {
                if Task.isCancelled || matches.count >= maxResults { break }
                let ext = fileURL.pathExtension.lowercased()
                if !textExtensions.contains(ext) && !ext.isEmpty { continue }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                      let size = attrs[.size] as? Int, size <= 2_000_000,
                      let text = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

                let rel = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
                let lines = text.components(separatedBy: .newlines)
                for (index, lineText) in lines.enumerated() {
                    if matches.count >= maxResults { break }
                    let matched: Bool
                    if let regex {
                        let r = NSRange(lineText.startIndex..<lineText.endIndex, in: lineText)
                        matched = regex.firstMatch(in: lineText, range: r) != nil
                    } else if caseSensitive {
                        matched = lineText.contains(query)
                    } else {
                        matched = lineText.localizedCaseInsensitiveContains(query)
                    }
                    if matched {
                        matches.append(WorkspaceSearchMatch(
                            fileURL: fileURL,
                            relativePath: rel,
                            line: index + 1,
                            preview: lineText.trimmingCharacters(in: .whitespaces)
                        ))
                    }
                }
            }
            return matches
        }.value
    }

    // MARK: - Xcode & Plist Inspection

    public func inspectXcodeAndPlistMetadata() {
        guard let root = activeProject?.rootURL else {
            xcodeSummary = nil
            workspaceSummary = nil
            infoPlistURL = nil
            appMetadata = nil
            return
        }

        let fm = FileManager.default
        let topItems = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []

        if let ws = topItems.first(where: { $0.pathExtension == "xcworkspace" }) {
            workspaceSummary = try? XcodeProjectParser.inspectWorkspace(at: ws)
        } else {
            workspaceSummary = nil
        }

        if let xp = topItems.first(where: { $0.pathExtension == "xcodeproj" }) {
            xcodeSummary = try? XcodeProjectParser.inspectProject(at: xp)
        } else {
            xcodeSummary = nil
        }

        // Locate Info.plist (not inside .xcodeproj/.xcassets)
        let candidatePlists = allIndexedFiles.filter {
            $0.lastPathComponent == "Info.plist" && !$0.path.contains(".xcodeproj") && !$0.path.contains(".zxcode")
        }
        if let plist = candidatePlists.first {
            infoPlistURL = plist
            appMetadata = try? PlistInspector.inspectInfoPlist(at: plist)
        } else {
            infoPlistURL = nil
            appMetadata = nil
        }
    }

    // MARK: - Helpers

    private func detectOrLoadConfig(at rootURL: URL) -> ZXProjectConfig {
        let configURL = rootURL.appendingPathComponent("zxcode.json")
        if let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(ZXProjectConfig.self, from: data) {
            return decoded
        }

        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
        var kind: ProjectKind = .blank
        var entry = ""

        if items.contains(where: { $0.pathExtension == "xcodeproj" || $0.pathExtension == "xcworkspace" }) {
            kind = .xcodeProject
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("main.py").path) {
            kind = .python
            entry = "main.py"
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("src/main.c").path) {
            kind = .cConsole
            entry = "src/main.c"
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("src/main.cpp").path) {
            kind = .cppConsole
            entry = "src/main.cpp"
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("src/main.wat").path) {
            kind = .webAssembly
            entry = "src/main.wat"
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("src/index.ts").path) {
            kind = .typescript
            entry = "src/index.ts"
        } else if fm.fileExists(atPath: rootURL.appendingPathComponent("src/index.js").path) {
            kind = .javascript
            entry = "src/index.js"
        }

        return ZXProjectConfig(
            name: rootURL.lastPathComponent,
            kind: kind,
            entryFile: entry
        )
    }

    private func uniqueFolderName(base: String) -> String {
        let sanitized = base.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let clean = sanitized.isEmpty ? "ZXProject" : sanitized
        let fm = FileManager.default
        var candidate = clean
        var index = 2
        while fm.fileExists(atPath: storage.projectsDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(clean)-\(index)"
            index += 1
        }
        return candidate
    }

    private func recordRecent(_ project: ZXProject) {
        recentProjects.removeAll { $0.rootPath == project.rootPath }
        recentProjects.insert(project, at: 0)
        if recentProjects.count > 25 {
            recentProjects = Array(recentProjects.prefix(25))
        }
        saveRecentProjects()
    }

    private func loadRecentProjects() {
        guard let data = try? Data(contentsOf: recentsURL),
              let decoded = try? JSONDecoder().decode([ZXProject].self, from: data) else {
            recentProjects = []
            return
        }
        recentProjects = decoded.filter { FileManager.default.fileExists(atPath: $0.rootPath) || $0.securityBookmarkData != nil }
    }

    private func saveRecentProjects() {
        if let data = try? JSONEncoder().encode(recentProjects) {
            try? data.write(to: recentsURL, options: .atomic)
        }
    }
}
