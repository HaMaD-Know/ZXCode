import Foundation

@MainActor
public final class AIAgentController: ObservableObject {
    @Published public var config: AIProviderConfig {
        didSet { saveConfig() }
    }
    @Published public var messages: [AIChatMessage] = []
    @Published public var proposedChanges: [AIProposedChange] = []
    @Published public private(set) var isBusy = false
    @Published public var lastError: String?

    private let service: AIService
    private let keychain: KeychainStore

    public init(service: AIService = AIService(), keychain: KeychainStore = .shared) {
        self.service = service
        self.keychain = keychain
        if let data = UserDefaults.standard.data(forKey: "zxcode.ai.config"),
           let decoded = try? JSONDecoder().decode(AIProviderConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = AIProviderConfig()
        }
    }

    public var hasConfiguredKey: Bool {
        service.hasAPIKey(for: config.provider)
    }

    public func sendUserPrompt(
        _ prompt: String,
        activeCode: String? = nil,
        activeFileName: String? = nil,
        buildErrors: [String] = []
    ) async {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        lastError = nil
        var enriched = trimmed
        if let activeCode, !activeCode.isEmpty {
            let fileLabel = activeFileName ?? "ActiveFile"
            enriched += "\n\n[Active File: \(fileLabel)]\n```\n\(String(activeCode.prefix(8000)))\n```"
        }
        if !buildErrors.isEmpty {
            enriched += "\n\n[Recent Diagnostics]\n" + buildErrors.prefix(10).joined(separator: "\n")
        }

        messages.append(AIChatMessage(role: .user, text: trimmed))
        isBusy = true
        defer { isBusy = false }

        do {
            var requestMessages = Array(messages.dropLast())
            requestMessages.append(AIChatMessage(role: .user, text: enriched))
            let reply = try await service.sendChat(
                config: config,
                messages: requestMessages,
                systemPrompt: "You are ZXCode AI Assistant inside a native iPadOS IDE. Provide concise, accurate code explanations, bug fixes, and architecture advice."
            )
            messages.append(AIChatMessage(role: .assistant, text: reply))
        } catch {
            lastError = LogSanitizer.redact(error.localizedDescription, secrets: currentSecrets())
        }
    }

    public func runQuickAction(
        _ action: AIQuickAction,
        selectedOrActiveCode: String,
        fileName: String,
        diagnostics: [Diagnostic],
        buildLogs: [BuildLogEntry]
    ) async {
        let diagLines = diagnostics.map { "\($0.severity.rawValue): line \($0.line) - \($0.message)" }
        let logTail = buildLogs.suffix(20).map(\.message)

        let prompt: String
        switch action {
        case .explainCode: prompt = "Explain what this code in \(fileName) does clearly and concisely."
        case .findBugs: prompt = "Find potential bugs, edge cases, or memory issues in \(fileName)."
        case .suggestFixes: prompt = "Suggest concrete fixes for the issues in \(fileName)."
        case .generateFunction: prompt = "Generate a clean helper function complementing the code in \(fileName)."
        case .explainCompilerError: prompt = "Explain these compiler diagnostics and how to fix them:\n\(diagLines.joined(separator: "\n"))"
        case .analyzeBuildLog: prompt = "Analyze this build log and diagnose any problems:\n\(logTail.joined(separator: "\n"))"
        case .optimize: prompt = "Suggest performance and memory optimizations (targeting ARM64 iPad Pro M2) for \(fileName)."
        case .refactor: prompt = "Suggest a cleaner, modular refactoring for \(fileName)."
        case .reviewArchitecture: prompt = "Review the structure and modularity of \(fileName)."
        }

        await sendUserPrompt(prompt, activeCode: selectedOrActiveCode, activeFileName: fileName, buildErrors: diagLines)
    }

    // MARK: - Safe Agent Mode (Examine -> Propose -> Review -> Apply -> Validate -> Revert)

    public func proposeAgentModifications(
        task: String,
        projectRoot: URL,
        candidateFiles: [URL]
    ) async {
        lastError = nil
        isBusy = true
        defer { isBusy = false }

        var contextSnippets: [String] = []
        var totalChars = 0
        for url in candidateFiles.prefix(8) {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let rel = url.path.replacingOccurrences(of: projectRoot.path + "/", with: "")
            let snippet = String(text.prefix(4000))
            contextSnippets.append("FILE: \(rel)\n```\n\(snippet)\n```")
            totalChars += snippet.count
            if totalChars > 24_000 { break }
        }

        let systemPrompt = """
        You are ZXCode Agent. Propose safe, minimal file edits as a JSON array ONLY (no markdown fences outside JSON):
        [{"path": "relative/path", "summary": "reason", "content": "full updated file content"}]
        Never propose deleting files or wiping the project.
        """
        let userMsg = AIChatMessage(role: .user, text: "Task: \(task)\n\nProject Files:\n\(contextSnippets.joined(separator: "\n\n"))")

        do {
            let raw = try await service.sendChat(config: config, messages: [userMsg], systemPrompt: systemPrompt)
            let parsed = try parseAgentProposals(rawJSON: raw, projectRoot: projectRoot)
            proposedChanges = parsed
            messages.append(AIChatMessage(role: .assistant, text: "Agent proposed \(parsed.count) file modification(s). Review the diffs before applying."))
        } catch {
            lastError = LogSanitizer.redact(error.localizedDescription, secrets: currentSecrets())
        }
    }

    public func parseAgentProposals(rawJSON: String, projectRoot: URL) throws -> [AIProposedChange] {
        // Extract JSON array even if wrapped in code fences
        let cleaned = rawJSON
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let start = cleaned.firstIndex(of: "["),
              let end = cleaned.lastIndex(of: "]") else {
            throw NSError(domain: "ZXCode.Agent", code: 1, userInfo: [NSLocalizedDescriptionKey: "Agent did not return a JSON proposal array."])
        }

        let jsonSlice = String(cleaned[start...end])
        guard let data = jsonSlice.data(using: .utf8),
              let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "ZXCode.Agent", code: 2, userInfo: [NSLocalizedDescriptionKey: "Invalid Agent JSON proposal payload."])
        }

        let canonicalRoot = projectRoot.standardizedFileURL
        var proposals: [AIProposedChange] = []

        for item in items {
            guard let relPath = item["path"] as? String,
                  let newContent = item["content"] as? String else { continue }

            // Security guard: disallow path traversal or mass blanking
            if relPath.contains("..") || relPath.hasPrefix("/") { continue }
            let targetURL = canonicalRoot.appendingPathComponent(relPath).standardizedFileURL
            guard targetURL.path.hasPrefix(canonicalRoot.path + "/") else { continue }

            let original = (try? String(contentsOf: targetURL, encoding: .utf8)) ?? ""
            if !original.isEmpty && newContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Safety rule: refuse to silently wipe existing non-empty source files
                continue
            }

            let summary = (item["summary"] as? String) ?? "Update \(relPath)"
            proposals.append(AIProposedChange(
                relativePath: relPath,
                targetURL: targetURL,
                originalContent: original,
                proposedContent: newContent,
                summary: summary,
                status: .pending
            ))
        }
        return proposals
    }

    public func setProposalStatus(_ id: UUID, status: ProposedChangeStatus) {
        guard let idx = proposedChanges.firstIndex(where: { $0.id == id }) else { return }
        proposedChanges[idx].status = status
    }

    public func applyApprovedChanges(projectManager: ProjectManager, tabManager: EditorTabManager) throws -> Int {
        var applied = 0
        for idx in proposedChanges.indices where proposedChanges[idx].status == .approved {
            let change = proposedChanges[idx]
            try FileManager.default.createDirectory(at: change.targetURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try projectManager.writeTextFile(change.proposedContent, to: change.targetURL)
            proposedChanges[idx].status = .applied
            applied += 1
        }
        if applied > 0 {
            projectManager.reloadProjectTree()
            tabManager.reloadOpenFilesFromDisk(projectManager: projectManager)
        }
        return applied
    }

    public func revertChange(_ id: UUID, projectManager: ProjectManager, tabManager: EditorTabManager) throws {
        guard let idx = proposedChanges.firstIndex(where: { $0.id == id }),
              proposedChanges[idx].status == .applied else { return }
        let change = proposedChanges[idx]
        if change.originalContent.isEmpty && FileManager.default.fileExists(atPath: change.targetURL.path) {
            try FileManager.default.removeItem(at: change.targetURL)
        } else {
            try projectManager.writeTextFile(change.originalContent, to: change.targetURL)
        }
        proposedChanges[idx].status = .reverted
        projectManager.reloadProjectTree()
        tabManager.reloadOpenFilesFromDisk(projectManager: projectManager)
    }

    private func currentSecrets() -> [String] {
        AIProviderKind.allCases.compactMap { keychain.getSecret(forKey: $0.keychainAccountKey) }
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: "zxcode.ai.config")
        }
    }
}
