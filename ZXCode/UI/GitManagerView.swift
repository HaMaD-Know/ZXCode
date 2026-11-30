import SwiftUI

public struct GitManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var git: GitService

    @State private var commitMessage = ""
    @State private var newBranchName = ""
    @State private var remoteURLString = ""
    @State private var cloneURLString = ""
    @State private var errorText: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let root = projectManager.activeProject?.rootURL {
                        if !git.isRepository {
                            GroupBox("Initialize or Clone Git Repository") {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Git is 100% optional and requires no GitHub account.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Button("Initialize Local Repository") {
                                        runThrowing { try git.initRepository(at: root) }
                                    }
                                    .buttonStyle(.borderedProminent)

                                    Divider()
                                    HStack {
                                        TextField("https://github.com/org/repo.git", text: $cloneURLString)
                                            .textFieldStyle(.roundedBorder)
                                        Button("Clone to Workspace") {
                                            guard let url = URL(string: cloneURLString) else { return }
                                            let dest = StorageManager.shared.projectsDirectory.appendingPathComponent(url.deletingPathExtension().lastPathComponent)
                                            Task {
                                                do {
                                                    try await git.cloneRepository(from: url, to: dest)
                                                    let proj = try projectManager.openProject(at: dest)
                                                    appState.openProject(proj)
                                                    dismiss()
                                                } catch {
                                                    errorText = error.localizedDescription
                                                }
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } else {
                            // Branch & Sync Bar
                            GroupBox("Branch: \(git.currentBranchName)") {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Menu("Switch Branch (\(git.branches.count))") {
                                            ForEach(git.branches) { b in
                                                Button(b.isCurrent ? "✓ \(b.name)" : b.name) {
                                                    runThrowing { try git.switchBranch(named: b.name, at: root) }
                                                }
                                            }
                                        }
                                        .buttonStyle(.bordered)

                                        TextField("New branch name...", text: $newBranchName)
                                            .textFieldStyle(.roundedBorder)
                                            .frame(maxWidth: 180)
                                        Button("Create") {
                                            runThrowing { try git.createBranch(named: newBranchName, at: root); newBranchName = "" }
                                        }
                                        .buttonStyle(.bordered)
                                        .disabled(newBranchName.isEmpty)

                                        Spacer()

                                        Button("Fetch") { Task { try? await git.fetch(at: root) } }.buttonStyle(.bordered)
                                        Button("Pull") { Task { try? await git.pull(at: root) } }.buttonStyle(.bordered)
                                        Button("Push") { Task { try? await git.push(at: root) } }.buttonStyle(.bordered)
                                    }

                                    HStack {
                                        TextField("Add origin remote URL...", text: $remoteURLString)
                                            .textFieldStyle(.roundedBorder)
                                        Button("Add Remote") {
                                            if let u = URL(string: remoteURLString) {
                                                runThrowing { try git.addRemote(named: "origin", url: u, at: root); remoteURLString = "" }
                                            }
                                        }
                                        .buttonStyle(.bordered)
                                    }
                                }
                            }

                            // Working Tree Changes & Commit
                            GroupBox("Changes (\(git.statusItems.count))") {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Button("Stage All") { runThrowing { try git.stageAll(at: root) } }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                        Spacer()
                                        Button("Refresh") { git.refresh(at: root) }
                                            .buttonStyle(.bordered)
                                            .controlSize(.small)
                                    }

                                    ForEach(git.statusItems) { item in
                                        HStack {
                                            Text(item.path).font(.caption.monospaced())
                                            Spacer()
                                            Text(item.statusLabel).font(.caption2).foregroundStyle(item.isStaged ? theme.palette.successColor : theme.palette.warningColor)
                                            Button(item.isStaged ? "Unstage" : "Stage") {
                                                runThrowing {
                                                    if item.isStaged { try git.unstage(path: item.path, at: root) }
                                                    else { try git.stage(path: item.path, at: root) }
                                                }
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }

                                    HStack {
                                        TextField("Commit message...", text: $commitMessage)
                                            .textFieldStyle(.roundedBorder)
                                        Button("Commit") {
                                            runThrowing {
                                                _ = try git.commit(message: commitMessage, at: root)
                                                commitMessage = ""
                                            }
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .disabled(commitMessage.trimmingCharacters(in: .whitespaces).isEmpty)
                                    }
                                }
                            }

                            if !git.conflicts.isEmpty {
                                GroupBox("Merge Conflicts (\(git.conflicts.count))") {
                                    ForEach(git.conflicts) { c in
                                        Text("\(c.relativePath) — \(c.conflictCount) conflict marker(s)")
                                            .font(.caption.monospaced())
                                            .foregroundStyle(theme.palette.errorColor)
                                    }
                                }
                            }

                            if !git.diffText.isEmpty {
                                GroupBox("Working Tree Diff") {
                                    ScrollView {
                                        Text(git.diffText)
                                            .font(.caption2.monospaced())
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .frame(maxHeight: 160)
                                }
                            }

                            GroupBox("Commit History (\(git.commits.count))") {
                                ForEach(git.commits) { c in
                                    HStack {
                                        Text(c.shortHash).font(.caption.monospaced()).foregroundStyle(theme.palette.accent)
                                        Text(c.message).font(.caption).lineLimit(1)
                                        Spacer()
                                        Text(c.authorName).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }

                    if let msg = git.lastMessage {
                        Text(msg).font(.caption).foregroundStyle(.secondary)
                    }
                    if let errorText {
                        Text(errorText).font(.caption).foregroundStyle(theme.palette.errorColor)
                    }
                }
                .padding(18)
            }
            .navigationTitle("Source Control (Git)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 740, minHeight: 580)
    }

    private func runThrowing(_ block: () throws -> Void) {
        errorText = nil
        do { try block() } catch { errorText = error.localizedDescription }
    }
}
