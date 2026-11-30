import SwiftUI

public struct AIAssistantView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var ai: AIAgentController
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var tabManager: EditorTabManager
    @EnvironmentObject var buildEngine: BuildEngine

    @State private var promptInput = ""
    @State private var agentMode = false

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Provider bar
                HStack(spacing: 10) {
                    Picker("Provider", selection: $ai.config.provider) {
                        ForEach(AIProviderKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    .frame(maxWidth: 210)
                    .onChange(of: ai.config.provider) { _, newKind in
                        ai.config.baseURL = newKind.defaultBaseURL
                        ai.config.model = newKind.defaultModel
                    }

                    TextField("Model", text: $ai.config.model)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 200)

                    Toggle("Agent Mode", isOn: $agentMode)
                        .toggleStyle(.switch)

                    Spacer()

                    if !ai.hasConfiguredKey {
                        Button("Set API Key") {
                            appState.activeSheet = .settings
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    } else {
                        Label("Keychain Ready", systemImage: "lock.shield.fill")
                            .font(.caption)
                            .foregroundStyle(theme.palette.successColor)
                    }
                }
                .padding(12)
                .background(theme.palette.toolbarBackground)

                Divider()

                // Quick Code Actions
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(AIQuickAction.allCases) { action in
                            Button(action.rawValue) {
                                Task {
                                    await ai.runQuickAction(
                                        action,
                                        selectedOrActiveCode: tabManager.activeTab?.content ?? "",
                                        fileName: tabManager.activeTab?.title ?? "Project",
                                        diagnostics: buildEngine.diagnostics,
                                        buildLogs: buildEngine.logs
                                    )
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(ai.isBusy)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                }

                Divider()

                // Chat + Agent Proposals
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if !ai.hasConfiguredKey {
                            Text("No API key configured for \(ai.config.provider.rawValue). ZXCode's editor, compilers, and IPA Builder work completely offline; configure an API key in Settings whenever you want AI assistance.")
                                .font(.caption)
                                .padding(10)
                                .background(theme.palette.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        ForEach(ai.messages) { msg in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(msg.role == .user ? "You" : "ZXCode AI")
                                    .font(.caption2.bold())
                                    .foregroundStyle(msg.role == .user ? theme.palette.accent : .secondary)
                                Text(msg.text)
                                    .font(.callout)
                                    .textSelection(.enabled)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(msg.role == .user ? theme.palette.accent.opacity(0.12) : theme.palette.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }

                        if !ai.proposedChanges.isEmpty {
                            Divider()
                            HStack {
                                Text("Agent Proposed Modifications (\(ai.proposedChanges.count))")
                                    .font(.headline)
                                Spacer()
                                Button("Apply Approved") {
                                    _ = try? ai.applyApprovedChanges(projectManager: projectManager, tabManager: tabManager)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            ForEach(ai.proposedChanges) { change in
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(change.relativePath).font(.subheadline.bold())
                                        Spacer()
                                        Text(change.status.rawValue).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(change.summary).font(.caption)
                                    Text(change.unifiedDiffPreview)
                                        .font(.caption2.monospaced())
                                        .padding(8)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(Color.black.opacity(0.25))
                                        .clipShape(RoundedRectangle(cornerRadius: 6))

                                    HStack {
                                        Button("Approve") { ai.setProposalStatus(change.id, status: .approved) }
                                            .buttonStyle(.borderedProminent).controlSize(.small)
                                        Button("Reject") { ai.setProposalStatus(change.id, status: .rejected) }
                                            .buttonStyle(.bordered).controlSize(.small)
                                        if change.status == .applied {
                                            Button("Revert") {
                                                try? ai.revertChange(change.id, projectManager: projectManager, tabManager: tabManager)
                                            }
                                            .buttonStyle(.bordered).controlSize(.small)
                                        }
                                    }
                                }
                                .padding(10)
                                .background(theme.palette.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }

                        if let err = ai.lastError {
                            Text(err).font(.caption).foregroundStyle(theme.palette.errorColor)
                        }
                    }
                    .padding(14)
                }

                Divider()

                HStack(spacing: 8) {
                    TextField(agentMode ? "Describe multi-file task for Agent Mode..." : "Ask AI about your code or build logs...", text: $promptInput)
                        .textFieldStyle(.roundedBorder)
                    if ai.isBusy {
                        ProgressView().controlSize(.small)
                    }
                    Button(agentMode ? "Propose" : "Send") {
                        let text = promptInput
                        promptInput = ""
                        Task {
                            if agentMode, let root = projectManager.activeProject?.rootURL {
                                await ai.proposeAgentModifications(
                                    task: text,
                                    projectRoot: root,
                                    candidateFiles: projectManager.allIndexedFiles
                                )
                            } else {
                                await ai.sendUserPrompt(
                                    text,
                                    activeCode: tabManager.activeTab?.content,
                                    activeFileName: tabManager.activeTab?.title,
                                    buildErrors: buildEngine.diagnostics.map(\.message)
                                )
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(promptInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || ai.isBusy)
                }
                .padding(12)
            }
            .navigationTitle("AI Coding Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 740, minHeight: 600)
    }
}
