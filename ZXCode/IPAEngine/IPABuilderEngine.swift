import Foundation
import CryptoKit

@MainActor
public final class IPABuilderEngine: ObservableObject {
    @Published public private(set) var isBuilding = false
    @Published public private(set) var progress: Double = 0
    @Published public private(set) var currentInspection: AppBundleInspection?
    @Published public private(set) var lastResult: IPABuildResult?
    @Published public private(set) var logs: [String] = []
    @Published public private(set) var history: [IPABuildHistoryItem] = []

    private let storage: StorageManager
    private let historyURL: URL

    public init(storage: StorageManager = .shared) {
        self.storage = storage
        self.historyURL = storage.ipaExportsDirectory.appendingPathComponent(".ipa_history.json")
        loadHistory()
    }

    @discardableResult
    public func inspectAppBundle(at url: URL) throws -> AppBundleInspection {
        let scoped = storage.beginSecurityScopedAccess(url: url)
        defer {
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        let inspection = try AppBundleInspector.inspect(appURL: url)
        currentInspection = inspection
        logs.append("[INSPECT] \(inspection.appName).app — Bundle ID: \(inspection.bundleIdentifier.isEmpty ? "(missing)" : inspection.bundleIdentifier), Arch: \(inspection.machOInfo.summary)")
        return inspection
    }

    public func buildUnsignedIPA(
        from appURL: URL,
        outputDirectory: URL? = nil
    ) async throws -> IPABuildResult {
        let start = Date()
        isBuilding = true
        progress = 0.05
        logs = []

        defer { isBuilding = false }

        let scoped = storage.beginSecurityScopedAccess(url: appURL)
        defer {
            if scoped { appURL.stopAccessingSecurityScopedResource() }
        }

        appendLog("Inspecting application bundle at \(appURL.lastPathComponent)...")
        let inspection = try AppBundleInspector.inspect(appURL: appURL)
        currentInspection = inspection
        progress = 0.20

        guard inspection.isPackageable else {
            let reason = inspection.infoPlistErrors.joined(separator: "; ")
            appendLog("[ERROR] Bundle validation failed: \(reason)")
            throw NSError(domain: "ZXCode.IPABuilder", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Cannot package IPA: \(reason)"
            ])
        }

        var warnings: [String] = inspection.infoPlistWarnings + inspection.resourceIssues
        appendLog("Bundle ID: \(inspection.bundleIdentifier) | Version: \(inspection.version) (\(inspection.buildNumber))")
        appendLog("Executable: \(inspection.executableName) | \(inspection.machOInfo.summary)")
        appendLog("Signature Status: \(inspection.signatureStatus.descriptionText)")
        appendLog("Unsigned IPA Mode: No Apple distribution signature will be applied. Existing bundle contents are preserved unmodified.")

        if !inspection.signatureStatus.isUnsigned {
            warnings.append("Source .app already contains signing metadata; ZXCode preserved it untouched without re-signing.")
        }

        // Stage Payload/<AppName>.app in temporary workspace
        let stagingDir = try storage.makeTempWorkspaceURL(prefix: "ipa-stage")
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        let payloadDir = stagingDir.appendingPathComponent("Payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payloadDir, withIntermediateDirectories: true)
        let stagedAppURL = payloadDir.appendingPathComponent(appURL.lastPathComponent, isDirectory: true)

        appendLog("Staging Payload/\(appURL.lastPathComponent)...")
        try FileManager.default.copyItem(at: appURL, to: stagedAppURL)
        progress = 0.50

        let outDir = outputDirectory ?? storage.ipaExportsDirectory
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        let safeVersion = inspection.version.isEmpty ? "1.0" : inspection.version
        let ipaFileName = "\(inspection.appName)-\(safeVersion)-Unsigned.ipa"
        let ipaURL = outDir.appendingPathComponent(ipaFileName)

        appendLog("Compressing Payload/ into \(ipaFileName)...")
        let zipProgress = Progress(totalUnitCount: 100)
        try SafeZipArchive.createArchive(from: payloadDir, to: ipaURL, shouldKeepParent: true, progress: zipProgress)
        progress = 0.80

        // Post-build verification pass (never assume archive succeeded blindly)
        appendLog("Verifying generated IPA structure...")
        let entries = try SafeZipArchive.listEntries(at: ipaURL)
        let expectedPrefix = "Payload/\(appURL.lastPathComponent)/"
        let hasInfoPlist = entries.contains { $0.path == "\(expectedPrefix)Info.plist" }
        let hasExecutable = entries.contains { $0.path == "\(expectedPrefix)\(inspection.executableName)" }

        guard hasInfoPlist && hasExecutable else {
            appendLog("[ERROR] Verification failed: IPA missing Info.plist or executable inside Payload/.")
            throw NSError(domain: "ZXCode.IPABuilder", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "IPA verification failed: missing Payload/\(appURL.lastPathComponent)/Info.plist or executable."
            ])
        }

        let attrs = try FileManager.default.attributesOfItem(atPath: ipaURL.path)
        let fileSize = (attrs[.size] as? Int64) ?? 0
        let ipaData = try Data(contentsOf: ipaURL, options: .mappedIfSafe)
        let digest = SHA256.hash(data: ipaData)
        let shaHex = digest.map { String(format: "%02x", $0) }.joined()
        let durationMs = Int(Date().timeIntervalSince(start) * 1000)

        appendLog("Verified \(entries.count) archive entries.")
        appendLog("SHA-256: \(shaHex)")
        appendLog("Size: \(StorageManager.formattedBytes(fileSize)) | Completed in \(durationMs) ms.")
        progress = 1.0

        let result = IPABuildResult(
            ipaURL: ipaURL,
            fileSizeBytes: fileSize,
            sha256Hex: shaHex,
            entryCount: entries.count,
            durationMs: durationMs,
            inspection: inspection,
            logs: logs,
            warnings: warnings
        )
        lastResult = result

        let historyItem = IPABuildHistoryItem(
            id: result.id,
            appName: inspection.appName,
            bundleIdentifier: inspection.bundleIdentifier,
            version: safeVersion,
            ipaPath: ipaURL.path,
            fileSizeBytes: fileSize,
            sha256Hex: shaHex,
            isUnsigned: inspection.signatureStatus.isUnsigned,
            createdAt: result.createdAt
        )
        history.insert(historyItem, at: 0)
        saveHistory()
        storage.refreshSummary()
        return result
    }

    private func appendLog(_ message: String) {
        logs.append(message)
    }

    private func loadHistory() {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([IPABuildHistoryItem].self, from: data) else {
            history = []
            return
        }
        history = decoded
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(Array(history.prefix(30))) {
            try? data.write(to: historyURL, options: .atomic)
        }
    }
}
