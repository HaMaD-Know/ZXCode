import XCTest
@testable import ZXCode

@MainActor
final class GitEngineTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "git-tests")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testInitStageCommitDiffAndBranchWorkflow() throws {
        let git = GitService()
        git.authorName = "ZX Tester"
        git.authorEmail = "tester@zxcode.local"

        try git.initRepository(at: tempRoot)
        XCTAssertTrue(git.isRepository)

        let fileURL = tempRoot.appendingPathComponent("README.md")
        try "# ZXCode Git Test\n".write(to: fileURL, atomically: true, encoding: .utf8)

        git.refresh(at: tempRoot)
        XCTAssertTrue(git.statusItems.contains { $0.path == "README.md" && $0.isUntracked })

        try git.stageAll(at: tempRoot)
        let firstCommit = try git.commit(message: "Initial commit", at: tempRoot)
        XCTAssertEqual(firstCommit.message.trimmingCharacters(in: .whitespacesAndNewlines), "Initial commit")
        XCTAssertEqual(git.commits.count, 1)

        // Modify file and verify diff
        try "# ZXCode Git Test\nUpdated line\n".write(to: fileURL, atomically: true, encoding: .utf8)
        git.refresh(at: tempRoot)
        XCTAssertTrue(git.diffText.contains("+Updated line"))

        try git.stageAll(at: tempRoot)
        _ = try git.commit(message: "Update README", at: tempRoot)
        XCTAssertEqual(git.commits.count, 2)

        // Create and switch branch
        try git.createBranch(named: "feature/editor", at: tempRoot)
        XCTAssertEqual(git.currentBranchName, "feature/editor")
        XCTAssertTrue(git.branches.contains { $0.name == "feature/editor" && $0.isCurrent })
    }
}
