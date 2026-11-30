import XCTest
import ZIPFoundation
@testable import ZXCode

@MainActor
final class ZipAndIPABuilderTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = try SampleFixtureHelper.makeTempRoot(prefix: "ipa-tests")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testZipSlipPathTraversalIsRejected() throws {
        XCTAssertThrowsError(try SafeZipArchive.validateEntryPath("../../etc/passwd", inside: tempRoot))
        XCTAssertThrowsError(try SafeZipArchive.validateEntryPath("/absolute/escape.txt", inside: tempRoot))

        // Build malicious zip with ../escape.txt
        let zipURL = tempRoot.appendingPathComponent("evil.zip")
        let archive = try Archive(url: zipURL, accessMode: .create)
        let payload = Data("malicious".utf8)
        try archive.addEntry(with: "../escape.txt", type: .file, uncompressedSize: Int64(payload.count)) { position, size in
            let start = Int(position)
            return payload[start..<min(payload.count, start + size)]
        }

        let extractDir = tempRoot.appendingPathComponent("extract")
        XCTAssertThrowsError(try SafeZipArchive.extract(zipURL: zipURL, to: extractDir)) { err in
            guard case SafeZipError.pathTraversalDetected = err else {
                XCTFail("Expected pathTraversalDetected, got \(err)")
                return
            }
        }
    }

    func testInspectValidAndInvalidAppBundles() throws {
        let validApp = try SampleFixtureHelper.createValidSampleAppBundle(in: tempRoot, appName: "SampleApp")
        let inspection = try AppBundleInspector.inspect(appURL: validApp)

        XCTAssertTrue(inspection.isPackageable)
        XCTAssertEqual(inspection.bundleIdentifier, "com.zxcode.sampleapp")
        XCTAssertEqual(inspection.executableName, "SampleApp")
        XCTAssertTrue(inspection.machOInfo.isValidMachO)
        XCTAssertTrue(inspection.machOInfo.supportsARM64Device)
        XCTAssertTrue(inspection.signatureStatus.isUnsigned)
        XCTAssertEqual(inspection.frameworks.first?.name, "SampleKit.framework")

        // Negative fixture: missing Info.plist
        let brokenApp = tempRoot.appendingPathComponent("Broken.app", isDirectory: true)
        try FileManager.default.createDirectory(at: brokenApp, withIntermediateDirectories: true)
        let brokenInsp = try AppBundleInspector.inspect(appURL: brokenApp)
        XCTAssertFalse(brokenInsp.isPackageable)
        XCTAssertFalse(brokenInsp.infoPlistErrors.isEmpty)

        // x86_64-only fixture should warn about missing ARM64
        let simApp = try SampleFixtureHelper.createValidSampleAppBundle(in: tempRoot, appName: "SimOnly", cpuType: 0x01000007)
        let simInsp = try AppBundleInspector.inspect(appURL: simApp)
        XCTAssertFalse(simInsp.machOInfo.supportsARM64Device)
        XCTAssertFalse(simInsp.infoPlistWarnings.isEmpty)
    }

    func testBuildAndVerifyUnsignedIPAFromSampleAppFixture() async throws {
        let storage = StorageManager(
            baseDocumentsURL: tempRoot.appendingPathComponent("Docs"),
            baseCachesURL: tempRoot.appendingPathComponent("Caches")
        )
        let builder = IPABuilderEngine(storage: storage)
        let sampleApp = try SampleFixtureHelper.createValidSampleAppBundle(in: tempRoot, appName: "SampleApp")

        let result = try await builder.buildUnsignedIPA(from: sampleApp)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.ipaURL.path))
        XCTAssertGreaterThan(result.fileSizeBytes, 0)
        XCTAssertEqual(result.sha256Hex.count, 64)
        XCTAssertTrue(result.inspection.signatureStatus.isUnsigned)

        let entries = try SafeZipArchive.listEntries(at: result.ipaURL)
        XCTAssertTrue(entries.contains { $0.path == "Payload/SampleApp.app/Info.plist" })
        XCTAssertTrue(entries.contains { $0.path == "Payload/SampleApp.app/SampleApp" })
        XCTAssertTrue(entries.contains { $0.path == "Payload/SampleApp.app/Frameworks/SampleKit.framework/SampleKit" })
        XCTAssertFalse(entries.contains { $0.path.contains("_CodeSignature") })
    }
}
