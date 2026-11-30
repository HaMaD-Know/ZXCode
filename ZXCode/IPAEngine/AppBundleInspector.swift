import Foundation

public enum AppBundleInspector {
    public static func inspect(appURL: URL) throws -> AppBundleInspection {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: appURL.path, isDirectory: &isDir), isDir.boolValue else {
            throw NSError(domain: "ZXCode.AppBundleInspector", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Selected .app bundle directory does not exist at \(appURL.path)."
            ])
        }

        let appName = appURL.deletingPathExtension().lastPathComponent
        let plistURL = appURL.appendingPathComponent("Info.plist")

        var bundleID = ""
        var version = ""
        var buildNumber = ""
        var minOS = ""
        var executableName = ""
        var infoErrors: [String] = []
        var infoWarnings: [String] = []

        if fm.fileExists(atPath: plistURL.path) {
            let validation = PlistInspector.validateInfoPlist(at: plistURL)
            infoErrors = validation.errors
            infoWarnings = validation.warnings
            if let meta = try? PlistInspector.inspectInfoPlist(at: plistURL) {
                bundleID = meta.bundleIdentifier
                version = meta.version
                buildNumber = meta.buildNumber
                minOS = meta.minimumOSVersion
                executableName = meta.executableName
            }
        } else {
            infoErrors.append("Missing Info.plist at root of \(appURL.lastPathComponent).")
        }

        let execURL = executableName.isEmpty ? nil : appURL.appendingPathComponent(executableName)
        let executableExists = execURL.map { fm.fileExists(atPath: $0.path) } ?? false
        if !executableExists && !executableName.isEmpty {
            infoErrors.append("Declared CFBundleExecutable '\(executableName)' was not found inside .app bundle.")
        }

        let machOInfo: MachOArchitectureInfo
        if let execURL, executableExists {
            machOInfo = inspectMachO(at: execURL)
            if !machOInfo.isValidMachO {
                infoWarnings.append("Executable '\(executableName)' does not carry a recognized Mach-O header.")
            } else if !machOInfo.supportsARM64Device {
                infoWarnings.append("Executable architectures (\(machOInfo.architectures.joined(separator: ", "))) do not include ARM64 for iPad hardware.")
            }
        } else {
            machOInfo = MachOArchitectureInfo(isValidMachO: false, isFatBinary: false, is64Bit: false, architectures: [], summary: "No executable")
        }

        // Check required resources / icons
        var resourceIssues: [String] = []
        let hasAssetsCar = fm.fileExists(atPath: appURL.appendingPathComponent("Assets.car").path)
        let hasAnyIcon = (try? fm.contentsOfDirectory(atPath: appURL.path))?.contains { $0.hasPrefix("AppIcon") } ?? false
        if !hasAssetsCar && !hasAnyIcon {
            resourceIssues.append("No Assets.car or AppIcon* image found in bundle root (optional for minimal apps, required for App Store).")
        }

        // Inspect Frameworks/
        var frameworks: [FrameworkInspectionItem] = []
        let fwDir = appURL.appendingPathComponent("Frameworks", isDirectory: true)
        if let fwContents = try? fm.contentsOfDirectory(at: fwDir, includingPropertiesForKeys: nil) {
            for item in fwContents.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let ext = item.pathExtension.lowercased()
                if ext == "framework" {
                    let fwName = item.deletingPathExtension().lastPathComponent
                    let hasBin = fm.fileExists(atPath: item.appendingPathComponent(fwName).path)
                    if !hasBin {
                        resourceIssues.append("Framework '\(item.lastPathComponent)' is missing its binary '\(fwName)'.")
                    }
                    frameworks.append(FrameworkInspectionItem(name: item.lastPathComponent, kind: "Framework", hasExecutableBinary: hasBin))
                } else if ext == "dylib" {
                    frameworks.append(FrameworkInspectionItem(name: item.lastPathComponent, kind: "Dynamic Library", hasExecutableBinary: true))
                }
            }
        }

        // Inspect signing status & provisioning profile (strictly read-only, never modifies)
        let codeSigURL = appURL.appendingPathComponent("_CodeSignature/CodeResources")
        let provURL = appURL.appendingPathComponent("embedded.mobileprovision")
        let hasCodeResources = fm.fileExists(atPath: codeSigURL.path)
        let hasProv = fm.fileExists(atPath: provURL.path)

        var entitlementsSummary: [String] = []
        if hasProv, let provData = try? Data(contentsOf: provURL) {
            entitlementsSummary = extractProvisioningSummary(from: provData)
        }

        let sigStatus: SignatureStatus
        if !hasCodeResources && !hasProv {
            sigStatus = .unsigned
        } else {
            var parts: [String] = []
            if hasCodeResources { parts.append("_CodeSignature/CodeResources present") }
            if hasProv { parts.append("embedded.mobileprovision present") }
            sigStatus = .signed(hasCodeResources: hasCodeResources, hasProvisioningProfile: hasProv, summary: parts.joined(separator: " + "))
        }

        let sizeBytes = StorageManager.directorySize(at: appURL)

        return AppBundleInspection(
            appURL: appURL,
            appName: appName,
            bundleIdentifier: bundleID,
            version: version,
            buildNumber: buildNumber,
            minimumOSVersion: minOS,
            executableName: executableName,
            executableExists: executableExists,
            machOInfo: machOInfo,
            infoPlistErrors: infoErrors,
            infoPlistWarnings: infoWarnings,
            resourceIssues: resourceIssues,
            frameworks: frameworks,
            entitlementsSummary: entitlementsSummary,
            signatureStatus: sigStatus,
            totalSizeBytes: sizeBytes
        )
    }

    public static func inspectMachO(at binaryURL: URL) -> MachOArchitectureInfo {
        guard let handle = try? FileHandle(forReadingFrom: binaryURL),
              let header = try? handle.read(upToCount: 64) else {
            return MachOArchitectureInfo(isValidMachO: false, isFatBinary: false, is64Bit: false, architectures: [], summary: "Unreadable binary")
        }
        try? handle.close()
        guard header.count >= 8 else {
            return MachOArchitectureInfo(isValidMachO: false, isFatBinary: false, is64Bit: false, architectures: [], summary: "Too small (< 8 bytes)")
        }

        let magicLE = readUInt32LE(header, offset: 0)
        let magicBE = readUInt32BE(header, offset: 0)

        // MH_MAGIC_64 = 0xFEEDFACF, MH_MAGIC = 0xFEEDFACE
        if magicLE == 0xFEEDFACF || magicLE == 0xFEEDFACE {
            let is64 = magicLE == 0xFEEDFACF
            let cpuType = readUInt32LE(header, offset: 4)
            let arch = cpuName(cpuType: cpuType)
            return MachOArchitectureInfo(isValidMachO: true, isFatBinary: false, is64Bit: is64, architectures: [arch], summary: "Mach-O \(is64 ? "64-bit" : "32-bit") (\(arch))")
        }

        // FAT_MAGIC = 0xCAFEBABE (big-endian)
        if magicBE == 0xCAFEBABE {
            let count = Int(readUInt32BE(header, offset: 4))
            var archs: [String] = []
            for i in 0..<min(count, 4) {
                let off = 8 + i * 20
                if off + 4 <= header.count {
                    let cpu = readUInt32BE(header, offset: off)
                    archs.append(cpuName(cpuType: cpu))
                }
            }
            return MachOArchitectureInfo(isValidMachO: true, isFatBinary: true, is64Bit: true, architectures: archs, summary: "Universal Mach-O (\(archs.joined(separator: ", ")))")
        }

        return MachOArchitectureInfo(isValidMachO: false, isFatBinary: false, is64Bit: false, architectures: [], summary: String(format: "Unknown magic 0x%08X", magicLE))
    }

    private static func cpuName(cpuType: UInt32) -> String {
        switch cpuType {
        case 0x0100000C: return "arm64"
        case 0x0200000C: return "arm64_32"
        case 0x0000000C: return "arm"
        case 0x01000007: return "x86_64"
        case 0x00000007: return "i386"
        default: return String(format: "cpu(0x%X)", cpuType)
        }
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
    }

    private static func readUInt32BE(_ data: Data, offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
        | (UInt32(data[offset + 1]) << 16)
        | (UInt32(data[offset + 2]) << 8)
        | UInt32(data[offset + 3])
    }

    private static func extractProvisioningSummary(from data: Data) -> [String] {
        guard let startRange = data.range(of: Data("<plist".utf8)),
              let endRange = data.range(of: Data("</plist>".utf8), in: startRange.lowerBound..<data.endIndex) else {
            return ["embedded.mobileprovision present (binary CMS envelope)"]
        }
        let plistData = data[startRange.lowerBound..<endRange.upperBound]
        guard let dict = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] else {
            return ["embedded.mobileprovision present"]
        }
        var lines: [String] = []
        if let name = dict["Name"] as? String { lines.append("Profile: \(name)") }
        if let team = (dict["TeamName"] as? String) { lines.append("Team: \(team)") }
        if let ents = dict["Entitlements"] as? [String: Any] {
            for k in ents.keys.sorted() {
                lines.append("\(k): \(ents[k] ?? "")")
            }
        }
        return lines
    }
}
