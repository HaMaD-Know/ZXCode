import Foundation

enum SampleFixtureHelper {
    static func makeTempRoot(prefix: String = "zxcode-test") throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func makeMachOHeader(cpuType: UInt32 = 0x0100000C) -> Data {
        // Minimal 32-byte 64-bit Mach-O header (little-endian MH_MAGIC_64 = 0xFEEDFACF)
        var bytes = Data()
        func appendLE(_ value: UInt32) {
            var v = value.littleEndian
            withUnsafeBytes(of: &v) { bytes.append(contentsOf: $0) }
        }
        appendLE(0xFEEDFACF) // magic
        appendLE(cpuType)    // cputype (0x0100000C = ARM64, 0x01000007 = x86_64)
        appendLE(0)          // cpusubtype
        appendLE(2)          // MH_EXECUTE
        appendLE(0)          // ncmds
        appendLE(0)          // sizeofcmds
        appendLE(0)          // flags
        appendLE(0)          // reserved
        return bytes
    }

    static func createValidSampleAppBundle(in parentDir: URL, appName: String = "SampleApp", cpuType: UInt32 = 0x0100000C) throws -> URL {
        let fm = FileManager.default
        let appURL = parentDir.appendingPathComponent("\(appName).app", isDirectory: true)
        try fm.createDirectory(at: appURL, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.zxcode.sampleapp",
            "CFBundleExecutable": appName,
            "CFBundleName": appName,
            "CFBundleDisplayName": appName,
            "CFBundleShortVersionString": "1.2.0",
            "CFBundleVersion": "42",
            "CFBundlePackageType": "APPL",
            "MinimumOSVersion": "18.0",
            "UIDeviceFamily": [2]
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: appURL.appendingPathComponent("Info.plist"))

        try makeMachOHeader(cpuType: cpuType).write(to: appURL.appendingPathComponent(appName))
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: appURL.appendingPathComponent("AppIcon60x60@2x.png"))

        let fwURL = appURL.appendingPathComponent("Frameworks/SampleKit.framework", isDirectory: true)
        try fm.createDirectory(at: fwURL, withIntermediateDirectories: true)
        try makeMachOHeader(cpuType: cpuType).write(to: fwURL.appendingPathComponent("SampleKit"))

        return appURL
    }
}
