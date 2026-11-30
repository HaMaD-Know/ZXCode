import XCTest
@testable import ZXCode

@MainActor
final class ProjectManagerTests: XCTestCase {
    private var tempRoot: URL!
    private var storage: StorageManager!
    private var manager: ProjectManager!

    override func setUpWithError() throws {
        tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "pm-tests")
        storage = StorageManager(
            baseDocumentsURL: tempRoot.appendingPathComponent("Docs"),
            baseCachesURL: tempRoot.appendingPathComponent("Caches")
        )
        manager = ProjectManager(storage: storage)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testCreateIOSSwiftUIProjectAndInspectXcodeprojAndPlist() throws {
        let project = try manager.createProject(
            name: "SwiftUIDemo",
            kind: .iosSwiftUI,
            bundleIdentifier: "com.test.swiftuidemo",
            organizationName: "TestOrg",
            deploymentTarget: "18.0"
        )

        XCTAssertTrue(FileManager.default.fileExists(atPath: project.rootURL.appendingPathComponent("SwiftUIDemo/ContentView.swift").path))
        XCTAssertNotNil(manager.xcodeSummary)
        XCTAssertEqual(manager.xcodeSummary?.primaryTarget?.bundleIdentifier, "com.test.swiftuidemo")
        XCTAssertEqual(manager.appMetadata?.bundleIdentifier, "com.test.swiftuidemo")
        XCTAssertEqual(manager.appMetadata?.minimumOSVersion, "18.0")
    }

    func testFileCRUDAndZipImportExport() throws {
        let project = try manager.createProject(name: "FileOpsProj", kind: .cConsole)
        let dir = try manager.createDirectory(named: "helpers", in: project.rootURL)
        let file = try manager.createFile(named: "util.c", in: dir, initialContent: "int add(int a, int b) { return a + b; }")
        XCTAssertEqual(try manager.readTextFile(at: file), "int add(int a, int b) { return a + b; }")

        let renamed = try manager.renameItem(at: file, to: "math_util.c")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))

        let exportedZip = try manager.exportProjectAsZip(project)
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedZip.path))

        let imported = try manager.importZipArchive(at: exportedZip, projectName: "ImportedCopy")
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.rootURL.appendingPathComponent("helpers/math_util.c").path))

        try manager.deleteItem(at: imported.rootURL.appendingPathComponent("helpers"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: imported.rootURL.appendingPathComponent("helpers").path))
    }

    func testWorkspaceParsingAndLargeProjectIndexing() throws {
        let proj = try manager.createProject(name: "LargeWorkspace", kind: .blank)
        let wsDir = proj.rootURL.appendingPathComponent("Demo.xcworkspace", isDirectory: true)
        try FileManager.default.createDirectory(at: wsDir, withIntermediateDirectories: true)
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Workspace version = "1.0">
           <FileRef location = "group:App/App.xcodeproj"></FileRef>
           <FileRef location = "group:Core/Core.xcodeproj"></FileRef>
        </Workspace>
        """
        try xml.write(to: wsDir.appendingPathComponent("contents.xcworkspacedata"), atomically: true, encoding: .utf8)

        let wsSummary = try XcodeProjectParser.inspectWorkspace(at: wsDir)
        XCTAssertEqual(wsSummary.projectReferences, ["App/App.xcodeproj", "Core/Core.xcodeproj"])

        // Create 500 source files to validate M2 lazy directory loading & indexing
        let bulkDir = proj.rootURL.appendingPathComponent("BulkSources", isDirectory: true)
        try FileManager.default.createDirectory(at: bulkDir, withIntermediateDirectories: true)
        for i in 0..<500 {
            let f = bulkDir.appendingPathComponent("Module_\(i).swift")
            try "let value_\(i) = \(i)\n".write(to: f, atomically: true, encoding: .utf8)
        }
        manager.reloadProjectTree()
        XCTAssertGreaterThanOrEqual(manager.allIndexedFiles.count, 500)
    }
}
