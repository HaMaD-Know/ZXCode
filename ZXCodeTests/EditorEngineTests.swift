import XCTest
import UIKit
@testable import ZXCode

final class EditorEngineTests: XCTestCase {
    func testLanguageDetectionForAll15RequiredLanguages() {
        let cases: [(String, SourceLanguage)] = [
            ("App.swift", .swift),
            ("Bridge.m", .objectiveC),
            ("main.c", .c),
            ("engine.cpp", .cpp),
            ("index.js", .javascript),
            ("app.ts", .typescript),
            ("script.py", .python),
            ("index.html", .html),
            ("styles.css", .css),
            ("config.json", .json),
            ("Info.xml", .xml),
            ("workflow.yml", .yaml),
            ("init.lua", .lua),
            ("lib.rs", .rust),
            ("Main.kt", .kotlin)
        ]

        for (fileName, expected) in cases {
            let url = URL(fileURLWithPath: "/tmp/\(fileName)")
            XCTAssertEqual(SourceLanguage.detect(for: url), expected, "Failed detection for \(fileName)")
        }
    }

    func testSyntaxHighlightingTokensAcrossLanguages() {
        let swiftTokens = SyntaxHighlighter.tokenize("import SwiftUI\n@State var count = 42 // comment", language: .swift)
        XCTAssertTrue(swiftTokens.contains { $0.kind == .keyword })
        XCTAssertTrue(swiftTokens.contains { $0.kind == .type })
        XCTAssertTrue(swiftTokens.contains { $0.kind == .attribute })
        XCTAssertTrue(swiftTokens.contains { $0.kind == .number })
        XCTAssertTrue(swiftTokens.contains { $0.kind == .comment })

        let pyTokens = SyntaxHighlighter.tokenize("def greet(name):\n    return \"hi\"\n", language: .python)
        XCTAssertTrue(pyTokens.contains { $0.kind == .keyword })
        XCTAssertTrue(pyTokens.contains { $0.kind == .string })

        let jsonTokens = SyntaxHighlighter.tokenize("{\"bundleId\": \"com.zxcode\", \"valid\": true}", language: .json)
        XCTAssertTrue(jsonTokens.contains { $0.kind == .tag })
        XCTAssertTrue(jsonTokens.contains { $0.kind == .keyword })
    }

    func testSymbolAndFoldRegionExtractionAndCompletion() {
        let swiftSrc = """
        struct DemoView: View {
            var body: some View {
                Text("Hello")
            }
            func helper() {
                print("ok")
            }
        }
        """
        let symbols = SymbolExtractor.extractSymbols(from: swiftSrc, language: .swift)
        XCTAssertTrue(symbols.contains { $0.name == "DemoView" && $0.kind == .view })
        XCTAssertTrue(symbols.contains { $0.name == "helper()" && $0.kind == .function })

        let folds = SymbolExtractor.detectFoldRegions(in: swiftSrc, language: .swift)
        XCTAssertFalse(folds.isEmpty)

        let completions = CodeCompletionEngine.completions(
            prefix: "Demo",
            language: .swift,
            source: swiftSrc,
            workspaceSymbols: symbols
        )
        XCTAssertTrue(completions.contains { $0.label == "DemoView" })
    }

    @MainActor
    func testTabEditAndSaveRoundTrip() throws {
        let tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "editor-save")
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let storage = StorageManager(baseDocumentsURL: tempRoot, baseCachesURL: tempRoot)
        let pm = ProjectManager(storage: storage)
        let proj = try pm.createProject(name: "EditProj", kind: .python)
        let fileURL = proj.rootURL.appendingPathComponent("main.py")

        let tabMgr = EditorTabManager()
        try tabMgr.openFile(at: fileURL, projectManager: pm)
        guard let tabID = tabMgr.activeTabID else { return XCTFail("Missing active tab") }

        tabMgr.updateContent(for: tabID, newContent: "print('updated')\n")
        XCTAssertTrue(tabMgr.activeTab?.isDirty ?? false)

        try tabMgr.saveActiveTab(projectManager: pm)
        XCTAssertFalse(tabMgr.activeTab?.isDirty ?? true)
        XCTAssertEqual(try String(contentsOf: fileURL, encoding: .utf8), "print('updated')\n")
    }
}
