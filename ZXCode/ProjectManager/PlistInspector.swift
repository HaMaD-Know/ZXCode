import Foundation

public struct PlistEntry: Identifiable, Equatable, Sendable {
    public var id: String { key }
    public var key: String
    public var valueType: String
    public var displayValue: String

    public init(key: String, valueType: String, displayValue: String) {
        self.key = key
        self.valueType = valueType
        self.displayValue = displayValue
    }
}

public struct IOSAppMetadata: Equatable, Sendable {
    public var bundleIdentifier: String
    public var displayName: String
    public var bundleName: String
    public var version: String
    public var buildNumber: String
    public var minimumOSVersion: String
    public var executableName: String
    public var packageType: String
    public var deviceFamilies: [Int]
    public var supportedOrientations: [String]
    public var entries: [PlistEntry]

    public init(
        bundleIdentifier: String = "",
        displayName: String = "",
        bundleName: String = "",
        version: String = "1.0",
        buildNumber: String = "1",
        minimumOSVersion: String = "18.0",
        executableName: String = "",
        packageType: String = "APPL",
        deviceFamilies: [Int] = [],
        supportedOrientations: [String] = [],
        entries: [PlistEntry] = []
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.bundleName = bundleName
        self.version = version
        self.buildNumber = buildNumber
        self.minimumOSVersion = minimumOSVersion
        self.executableName = executableName
        self.packageType = packageType
        self.deviceFamilies = deviceFamilies
        self.supportedOrientations = supportedOrientations
        self.entries = entries
    }
}

public enum PlistInspectorError: LocalizedError {
    case fileNotFound(URL)
    case invalidPlist(String)

    public var errorDescription: String? {
        switch self {
        case .fileNotFound(let url):
            return "Property list not found at \(url.path)."
        case .invalidPlist(let reason):
            return "Invalid property list: \(reason)"
        }
    }
}

public enum PlistInspector {
    public static func readDictionary(at url: URL) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw PlistInspectorError.fileNotFound(url)
        }
        let data = try Data(contentsOf: url)
        var format: PropertyListSerialization.PropertyListFormat = .xml
        let obj = try PropertyListSerialization.propertyList(from: data, options: [], format: &format)
        guard let dict = obj as? [String: Any] else {
            throw PlistInspectorError.invalidPlist("Root object is not a dictionary.")
        }
        return dict
    }

    public static func writeDictionary(_ dict: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    public static func inspectInfoPlist(at url: URL) throws -> IOSAppMetadata {
        let dict = try readDictionary(at: url)
        let bundleID = dict["CFBundleIdentifier"] as? String ?? ""
        let bundleName = dict["CFBundleName"] as? String ?? ""
        let displayName = (dict["CFBundleDisplayName"] as? String) ?? bundleName
        let version = dict["CFBundleShortVersionString"] as? String ?? ""
        let buildNumber = dict["CFBundleVersion"] as? String ?? ""
        let minOS = (dict["MinimumOSVersion"] as? String) ?? (dict["LSMinimumSystemVersion"] as? String) ?? ""
        let executable = dict["CFBundleExecutable"] as? String ?? ""
        let packageType = dict["CFBundlePackageType"] as? String ?? ""
        let families = dict["UIDeviceFamily"] as? [Int] ?? []
        let orientations = (dict["UISupportedInterfaceOrientations~ipad"] as? [String])
            ?? (dict["UISupportedInterfaceOrientations"] as? [String])
            ?? []

        let entries = dict.keys.sorted().map { key -> PlistEntry in
            let val = dict[key]!
            let (typeName, formatted) = describeValue(val)
            return PlistEntry(key: key, valueType: typeName, displayValue: formatted)
        }

        return IOSAppMetadata(
            bundleIdentifier: bundleID,
            displayName: displayName,
            bundleName: bundleName,
            version: version,
            buildNumber: buildNumber,
            minimumOSVersion: minOS,
            executableName: executable,
            packageType: packageType,
            deviceFamilies: families,
            supportedOrientations: orientations,
            entries: entries
        )
    }

    public static func updateInfoPlist(at url: URL, key: String, value: Any) throws {
        var dict = try readDictionary(at: url)
        dict[key] = value
        try writeDictionary(dict, to: url)
    }

    public static func validateInfoPlist(at url: URL) -> (errors: [String], warnings: [String]) {
        var errors: [String] = []
        var warnings: [String] = []
        do {
            let meta = try inspectInfoPlist(at: url)
            if meta.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Missing required CFBundleIdentifier.")
            } else if meta.bundleIdentifier.contains("$(") {
                warnings.append("CFBundleIdentifier contains unresolved build variable '\(meta.bundleIdentifier)'.")
            }
            if meta.executableName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append("Missing required CFBundleExecutable.")
            } else if meta.executableName.contains("$(") {
                warnings.append("CFBundleExecutable contains unresolved build variable '\(meta.executableName)'.")
            }
            if meta.packageType != "APPL" {
                warnings.append("CFBundlePackageType is '\(meta.packageType.isEmpty ? "missing" : meta.packageType)' (expected 'APPL' for an application).")
            }
            if meta.version.isEmpty {
                warnings.append("CFBundleShortVersionString is empty.")
            }
            if meta.buildNumber.isEmpty {
                warnings.append("CFBundleVersion is empty.")
            }
            if meta.minimumOSVersion.isEmpty {
                warnings.append("MinimumOSVersion is not specified in Info.plist.")
            }
            if !meta.deviceFamilies.contains(2) && !meta.deviceFamilies.isEmpty {
                warnings.append("UIDeviceFamily \(meta.deviceFamilies) does not explicitly include iPad (2).")
            }
        } catch {
            errors.append(error.localizedDescription)
        }
        return (errors, warnings)
    }

    private static func describeValue(_ value: Any) -> (String, String) {
        switch value {
        case let b as Bool:
            return ("Boolean", b ? "YES" : "NO")
        case let n as NSNumber:
            return ("Number", n.stringValue)
        case let s as String:
            return ("String", s)
        case let arr as [Any]:
            return ("Array (\(arr.count))", arr.map { "\($0)" }.joined(separator: ", "))
        case let dict as [String: Any]:
            return ("Dictionary (\(dict.count))", "{\(dict.keys.sorted().joined(separator: ", "))}")
        case let d as Data:
            return ("Data", "\(d.count) bytes")
        default:
            return ("Value", String(describing: value))
        }
    }
}
