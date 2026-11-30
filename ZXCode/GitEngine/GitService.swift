import Foundation
import SwiftGitX

@MainActor
public final class GitService: ObservableObject {
    @Published public private(set) var isRepository = false
    @Published public private(set) var currentBranchName: String = "main"
    @Published public private(set) var statusItems: [GitStatusItem] = []
    @Published public private(set) var commits: [GitCommitItem] = []
    @Published public private(set) var branches: [GitBranchItem] = []
    @Published public private(set) var remotes: [String] = []
    @Published public private(set) var conflicts: [GitConflictItem] = []
    @Published public private(set) var diffText: String = ""
    @Published public private(set) var lastMessage: String?
    @Published public private(set) var isBusy = false

    @Published public var authorName: String {
        didSet { UserDefaults.standard.set(authorName, forKey: "zxcode.git.authorName") }
    }
    @Published public var authorEmail: String {
        didSet { UserDefaults.standard.set(authorEmail, forKey: "zxcode.git.authorEmail") }
    }

    public init() {
        self.authorName = UserDefaults.standard.string(forKey: "zxcode.git.authorName") ?? "ZXCode User"
        self.authorEmail = UserDefaults.standard.string(forKey: "zxcode.git.authorEmail") ?? "user@zxcode.local"
    }

    public func refresh(at repoURL: URL?) {
        guard let repoURL else {
            resetState()
            return
        }

        let gitDir = repoURL.appendingPathComponent(".git")
        guard FileManager.default.fileExists(atPath: gitDir.path) else {
            resetState()
            return
        }

        do {
            let repo = try Repository(at: repoURL, createIfNotExists: false)
            isRepository = true
            currentBranchName = (try? repo.branch.current.name) ?? "HEAD"

            // Status
            let entries = try repo.status()
            var items: [GitStatusItem] = []
            for entry in entries {
                if let idxDelta = entry.index {
                    let label = entry.status.contains(.indexNew) ? "Added" : (entry.status.contains(.indexDeleted) ? "Deleted" : "Staged")
                    items.append(GitStatusItem(path: idxDelta.newFile.path, statusLabel: label, isStaged: true, isUntracked: false))
                }
                if let wtDelta = entry.workingTree {
                    let untracked = entry.status.contains(.workingTreeNew)
                    let label = untracked ? "Untracked" : (entry.status.contains(.workingTreeDeleted) ? "Deleted" : "Modified")
                    items.append(GitStatusItem(path: wtDelta.newFile.path, statusLabel: label, isStaged: false, isUntracked: untracked))
                }
                if entry.status.contains(.conflicted), let path = entry.workingTree?.newFile.path ?? entry.index?.newFile.path {
                    items.append(GitStatusItem(path: path, statusLabel: "Conflicted", isStaged: false, isUntracked: false))
                }
            }
            statusItems = items.sorted { $0.path < $1.path }

            // Branches
            let branchList = try repo.branch.list(.local)
            branches = branchList.map {
                GitBranchItem(name: $0.name, isCurrent: $0.name == currentBranchName, isRemote: false)
            }

            // Remotes
            remotes = (try? repo.remote.list().map { "\($0.name) (\($0.url.absoluteString))" }) ?? []

            // Log (up to 40 commits)
            if let logSeq = try? repo.log(sorting: .none) {
                var history: [GitCommitItem] = []
                for commit in logSeq.prefix(40) {
                    history.append(GitCommitItem(
                        id: commit.id.hex,
                        shortHash: commit.id.abbreviated,
                        message: commit.message.trimmingCharacters(in: .whitespacesAndNewlines),
                        authorName: commit.author.name,
                        authorEmail: commit.author.email,
                        date: commit.date
                    ))
                }
                commits = history
            } else {
                commits = []
            }

            // Diff
            diffText = (try? renderDiff(repo: repo)) ?? ""
            conflicts = scanConflictMarkers(under: repoURL)
        } catch {
            resetState()
            lastMessage = error.localizedDescription
        }
    }

    public func initRepository(at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: true)
        try ensureAuthorConfigured(in: repo)
        refresh(at: repoURL)
        lastMessage = "Initialized Git repository."
    }

    public func cloneRepository(from remoteURL: URL, to localURL: URL) async throws {
        isBusy = true
        defer { isBusy = false }
        _ = try await Repository.clone(from: remoteURL, to: localURL)
        refresh(at: localURL)
        lastMessage = "Cloned \(remoteURL.lastPathComponent)."
    }

    public func stage(path: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try repo.add(path: path)
        refresh(at: repoURL)
    }

    public func stageAll(at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        let unstaged = statusItems.filter { !$0.isStaged }.map(\.path)
        if !unstaged.isEmpty {
            try repo.add(paths: unstaged)
        }
        refresh(at: repoURL)
    }

    public func unstage(path: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try repo.restore(.staged, paths: [path])
        refresh(at: repoURL)
    }

    @discardableResult
    public func commit(message: String, at repoURL: URL) throws -> GitCommitItem {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw NSError(domain: "ZXCode.Git", code: 1, userInfo: [NSLocalizedDescriptionKey: "Commit message cannot be empty."])
        }
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try ensureAuthorConfigured(in: repo)
        let c = try repo.commit(message: trimmed)
        refresh(at: repoURL)
        lastMessage = "Committed \(c.id.abbreviated): \(c.summary)"
        return GitCommitItem(
            id: c.id.hex,
            shortHash: c.id.abbreviated,
            message: c.message,
            authorName: c.author.name,
            authorEmail: c.author.email,
            date: c.date
        )
    }

    public func createBranch(named name: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        guard let headCommit = try repo.HEAD.target as? Commit else {
            throw NSError(domain: "ZXCode.Git", code: 2, userInfo: [NSLocalizedDescriptionKey: "Create an initial commit before branching."])
        }
        let branch = try repo.branch.create(named: name, target: headCommit)
        try repo.switch(to: branch)
        refresh(at: repoURL)
        lastMessage = "Created and switched to branch '\(name)'."
    }

    public func switchBranch(named name: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        let branch = try repo.branch.get(named: name, type: .local)
        try repo.switch(to: branch)
        refresh(at: repoURL)
        lastMessage = "Switched to branch '\(name)'."
    }

    public func deleteBranch(named name: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        let branch = try repo.branch.get(named: name, type: .local)
        try repo.branch.delete(branch)
        refresh(at: repoURL)
        lastMessage = "Deleted branch '\(name)'."
    }

    public func addRemote(named name: String, url: URL, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        _ = try repo.remote.add(named: name, at: url)
        refresh(at: repoURL)
        lastMessage = "Added remote '\(name)'."
    }

    public func fetch(at repoURL: URL) async throws {
        isBusy = true
        defer { isBusy = false }
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try await repo.fetch()
        refresh(at: repoURL)
        lastMessage = "Fetched remote refs."
    }

    public func push(at repoURL: URL) async throws {
        isBusy = true
        defer { isBusy = false }
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try await repo.push()
        refresh(at: repoURL)
        lastMessage = "Pushed branch '\(currentBranchName)' to remote."
    }

    public func pull(at repoURL: URL) async throws {
        isBusy = true
        defer { isBusy = false }
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        try await repo.fetch()
        let current = try repo.branch.current
        if let upstream = current.upstream as? Branch,
           let upstreamCommit = upstream.target as? Commit {
            try repo.reset(to: upstreamCommit, mode: .soft)
            lastMessage = "Fetched and fast-forwarded to \(upstream.name)."
        } else {
            lastMessage = "Fetched remote updates (no upstream branch configured for automatic fast-forward)."
        }
        refresh(at: repoURL)
    }

    public func mergeBranch(named sourceBranchName: String, at repoURL: URL) throws {
        let repo = try Repository(at: repoURL, createIfNotExists: false)
        let sourceBranch = try repo.branch.get(named: sourceBranchName, type: .local)
        guard let targetCommit = sourceBranch.target as? Commit,
              let headCommit = try repo.HEAD.target as? Commit else {
            throw NSError(domain: "ZXCode.Git", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unable to resolve commits for merge."])
        }
        let headTree = try headCommit.tree
        let targetTree = try targetCommit.tree
        let diff = try repo.diff(from: headTree, to: targetTree)
        if diff.changes.isEmpty {
            lastMessage = "Already up to date with '\(sourceBranchName)'."
            return
        }

        // Apply non-conflicting incoming changes or generate conflict markers if local working tree modified same file
        let modifiedPaths = Set(statusItems.map(\.path))
        var conflictCount = 0

        for delta in diff.changes {
            let path = delta.newFile.path
            let fileURL = repoURL.appendingPathComponent(path)
            if modifiedPaths.contains(path), FileManager.default.fileExists(atPath: fileURL.path),
               let localText = try? String(contentsOf: fileURL, encoding: .utf8),
               let entry = targetTree.entries.first(where: { $0.name == URL(fileURLWithPath: path).lastPathComponent }),
               let blob: Blob = try? repo.show(id: entry.id),
               let incomingText = String(data: blob.content, encoding: .utf8) {
                let merged = """
                <<<<<<< HEAD (\(currentBranchName))
                \(localText)
                =======
                \(incomingText)
                >>>>>>> \(sourceBranchName)
                """
                try merged.write(to: fileURL, atomically: true, encoding: .utf8)
                conflictCount += 1
            }
        }

        if conflictCount == 0 {
            try repo.reset(to: targetCommit, mode: .soft)
            lastMessage = "Merged '\(sourceBranchName)' cleanly."
        } else {
            lastMessage = "Merge produced \(conflictCount) conflict(s); inspect in Conflict Inspector."
        }
        refresh(at: repoURL)
    }

    private func ensureAuthorConfigured(in repo: Repository) throws {
        let existingName = try? repo.config.string(forKey: "user.name")
        let existingEmail = try? repo.config.string(forKey: "user.email")
        if (existingName ?? "").isEmpty {
            try repo.config.set("user.name", to: authorName.isEmpty ? "ZXCode User" : authorName)
        }
        if (existingEmail ?? "").isEmpty {
            try repo.config.set("user.email", to: authorEmail.isEmpty ? "user@zxcode.local" : authorEmail)
        }
    }

    private func renderDiff(repo: Repository) throws -> String {
        let diff = try repo.diff(to: .workingTree)
        if diff.patches.isEmpty { return "" }
        var lines: [String] = []
        for patch in diff.patches {
            lines.append("diff --git a/\(patch.delta.oldFile.path) b/\(patch.delta.newFile.path)")
            for hunk in patch.hunks {
                lines.append(hunk.header.trimmingCharacters(in: .newlines))
                for line in hunk.lines {
                    lines.append("\(line.type.rawValue)\(line.content.trimmingCharacters(in: .newlines))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func scanConflictMarkers(under rootURL: URL) -> [GitConflictItem] {
        var found: [GitConflictItem] = []
        guard let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        for case let url as URL in enumerator {
            if url.path.contains("/.git/") { continue }
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  text.contains("<<<<<<<"), text.contains("======="), text.contains(">>>>>>>") else { continue }
            let count = text.components(separatedBy: "<<<<<<<").count - 1
            let rel = url.path.replacingOccurrences(of: rootURL.path + "/", with: "")
            found.append(GitConflictItem(fileURL: url, relativePath: rel, conflictCount: count))
        }
        return found
    }

    private func resetState() {
        isRepository = false
        currentBranchName = "main"
        statusItems = []
        commits = []
        branches = []
        remotes = []
        conflicts = []
        diffText = ""
    }
}
