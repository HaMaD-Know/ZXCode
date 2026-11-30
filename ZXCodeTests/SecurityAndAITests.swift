import XCTest
@testable import ZXCode

final class SecurityAndAITests: XCTestCase {
    func testKeychainAbstractionAndLogRedaction() throws {
        let store = KeychainStore(service: "test.service", backend: InMemorySecretBackend())
        try store.setSecret("sk-supersecret1234567890", forKey: "openai")
        XCTAssertEqual(store.getSecret(forKey: "openai"), "sk-supersecret1234567890")

        let redacted = LogSanitizer.redact(
            "Request failed using sk-supersecret1234567890 and AIzaSyDummyKey1234567890",
            secrets: ["sk-supersecret1234567890"]
        )
        XCTAssertFalse(redacted.contains("sk-supersecret1234567890"))
        XCTAssertFalse(redacted.contains("AIzaSyDummyKey1234567890"))
        XCTAssertTrue(redacted.contains("[REDACTED]"))

        try store.deleteSecret(forKey: "openai")
        XCTAssertNil(store.getSecret(forKey: "openai"))
    }

    func testAIProviderRequestConstruction() throws {
        let service = AIService(keychain: KeychainStore(backend: InMemorySecretBackend()))
        let msg = [AIChatMessage(role: .user, text: "Explain this")]

        let openAIReq = try service.buildRequest(config: AIProviderConfig(provider: .openAI), messages: msg, systemPrompt: "Sys", apiKey: "k1")
        XCTAssertEqual(openAIReq.value(forHTTPHeaderField: "Authorization"), "Bearer k1")
        XCTAssertTrue(openAIReq.url?.absoluteString.hasSuffix("/chat/completions") ?? false)

        let geminiReq = try service.buildRequest(config: AIProviderConfig(provider: .gemini), messages: msg, systemPrompt: "Sys", apiKey: "k2")
        XCTAssertTrue(geminiReq.url?.absoluteString.contains(":generateContent") ?? false)

        let claudeReq = try service.buildRequest(config: AIProviderConfig(provider: .anthropic), messages: msg, systemPrompt: "Sys", apiKey: "k3")
        XCTAssertEqual(claudeReq.value(forHTTPHeaderField: "x-api-key"), "k3")
        XCTAssertEqual(claudeReq.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
    }

    @MainActor
    func testAIAgentProposalReviewApplyRevertAndSafetyGuards() throws {
        let tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "ai-agent")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storage = StorageManager(baseDocumentsURL: tempRoot.appendingPathComponent("Docs"), baseCachesURL: tempRoot.appendingPathComponent("Caches"))
        let pm = ProjectManager(storage: storage)
        let tabMgr = EditorTabManager()
        let project = try pm.createProject(name: "AgentProj", kind: .python)
        let mainPy = project.rootURL.appendingPathComponent("main.py")

        let controller = AIAgentController(service: AIService(keychain: KeychainStore(backend: InMemorySecretBackend())), keychain: KeychainStore(backend: InMemorySecretBackend()))
        let payload = """
        [
          {"path": "../escape.py", "summary": "Should be blocked", "content": "bad"},
          {"path": "main.py", "summary": "Should block empty wipe", "content": ""},
          {"path": "main.py", "summary": "Add greeting", "content": "print('Agent Updated')\\n"}
        ]
        """
        let proposals = try controller.parseAgentProposals(rawJSON: payload, projectRoot: project.rootURL)
        XCTAssertEqual(proposals.count, 1)
        XCTAssertEqual(proposals.first?.relativePath, "main.py")

        controller.proposedChanges = proposals
        controller.setProposalStatus(proposals[0].id, status: .approved)
        let appliedCount = try controller.applyApprovedChanges(projectManager: pm, tabManager: tabMgr)
        XCTAssertEqual(appliedCount, 1)
        XCTAssertEqual(try String(contentsOf: mainPy, encoding: .utf8), "print('Agent Updated')\n")

        try controller.revertChange(proposals[0].id, projectManager: pm, tabManager: tabMgr)
        XCTAssertNotEqual(try String(contentsOf: mainPy, encoding: .utf8), "print('Agent Updated')\n")

        // Verify StorageManager temp cleanup preserves user projects
        let junkTemp = try storage.makeTempWorkspaceURL(prefix: "junk")
        try "temp".write(to: junkTemp.appendingPathComponent("temp.txt"), atomically: true, encoding: .utf8)
        let freed = try storage.cleanTemporaryBuildCache()
        XCTAssertGreaterThan(freed, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mainPy.path))
    }
}
