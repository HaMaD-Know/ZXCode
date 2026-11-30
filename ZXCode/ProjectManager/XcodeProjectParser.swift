import Foundation

public struct XcodeTargetSummary: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public let name: String
    public let productType: String
    public let bundleIdentifier: String?
    public let deploymentTarget: String?
    public let swiftVersion: String?
    public let entitlementsPath: String?
    public let infoPlistPath: String?
    public let frameworks: [String]
}

public struct XcodePackageDependency: Identifiable, Equatable, Sendable {
    public var id: String { url }
    public let name: String
    public let url: String
    public let requirement: String
}

public struct XcodeProjectSummary: Equatable, Sendable {
    public let projectURL: URL
    public let projectName: String
    public let targets: [XcodeTargetSummary]
    public let packages: [XcodePackageDependency]
    public let referencedFiles: [String]
    public let configurations: [String]
    public let warnings: [String]

    public var primaryTarget: XcodeTargetSummary? { targets.first }
}

public struct XcodeWorkspaceSummary: Equatable, Sendable {
    public let workspaceURL: URL
    public let projectReferences: [String]
}

public enum XcodeProjectParser {
    public static func inspectProject(at xcodeprojURL: URL) throws -> XcodeProjectSummary {
        let pbxprojURL = xcodeprojURL.appendingPathComponent("project.pbxproj")
        guard FileManager.default.fileExists(atPath: pbxprojURL.path) else {
            throw NSError(domain: "ZXCode.XcodeParser", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Missing project.pbxproj inside \(xcodeprojURL.lastPathComponent)."
            ])
        }

        let rawText = try String(contentsOf: pbxprojURL, encoding: .utf8)
        var warnings: [String] = []

        // Parse OpenStep plist when valid (Foundation PropertyListSerialization handles OpenStep ASCII plists cleanly!)
        var parsedRoot: [String: Any]?
        if let data = rawText.data(using: .utf8) {
            var format: PropertyListSerialization.PropertyListFormat = .openStep
            if let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] {
                parsedRoot = obj
            }
        }

        var targets: [XcodeTargetSummary] = []
        var packages: [XcodePackageDependency] = []
        var referencedFiles: [String] = []
        var configNames: Set<String> = []

        if let root = parsedRoot, let objects = root["objects"] as? [String: [String: Any]] {
            // Collect file references & frameworks
            var fileRefByID: [String: String] = [:]
            var buildFileToName: [String: String] = [:]

            for (objID, obj) in objects {
                let isa = obj["isa"] as? String ?? ""
                if isa == "PBXFileReference" {
                    let path = (obj["path"] as? String) ?? (obj["name"] as? String) ?? ""
                    if !path.isEmpty {
                        fileRefByID[objID] = path
                        referencedFiles.append(path)
                    }
                } else if isa == "XCRemoteSwiftPackageReference" {
                    let repoURL = obj["repositoryURL"] as? String ?? ""
                    let name = URL(string: repoURL)?.deletingPathExtension().lastPathComponent ?? repoURL
                    let reqDict = obj["requirement"] as? [String: Any]
                    let kind = reqDict?["kind"] as? String ?? "version"
                    let minVer = reqDict?["minimumVersion"] as? String ?? reqDict?["branch"] as? String ?? ""
                    packages.append(XcodePackageDependency(
                        name: name,
                        url: repoURL,
                        requirement: minVer.isEmpty ? kind : "\(kind): \(minVer)"
                    ))
                }
            }

            for (objID, obj) in objects where (obj["isa"] as? String) == "PBXBuildFile" {
                if let fileRef = obj["fileRef"] as? String, let name = fileRefByID[fileRef] {
                    buildFileToName[objID] = name
                }
            }

            for (_, obj) in objects where (obj["isa"] as? String) == "PBXNativeTarget" {
                let name = obj["name"] as? String ?? "Target"
                let productType = obj["productType"] as? String ?? ""

                var bundleID: String?
                var deployTarget: String?
                var swiftVer: String?
                var entitlements: String?
                var infoPlist: String?

                if let configListID = obj["buildConfigurationList"] as? String,
                   let configList = objects[configListID],
                   let configIDs = configList["buildConfigurations"] as? [String] {
                    for cfgID in configIDs {
                        if let cfg = objects[cfgID] {
                            if let cfgName = cfg["name"] as? String {
                                configNames.insert(cfgName)
                            }
                            if let settings = cfg["buildSettings"] as? [String: Any] {
                                bundleID = bundleID ?? (settings["PRODUCT_BUNDLE_IDENTIFIER"] as? String)
                                deployTarget = deployTarget ?? (settings["IPHONEOS_DEPLOYMENT_TARGET"] as? String)
                                swiftVer = swiftVer ?? (settings["SWIFT_VERSION"] as? String)
                                entitlements = entitlements ?? (settings["CODE_SIGN_ENTITLEMENTS"] as? String)
                                infoPlist = infoPlist ?? (settings["INFOPLIST_FILE"] as? String)
                            }
                        }
                    }
                }

                var frameworks: [String] = []
                if let phaseIDs = obj["buildPhases"] as? [String] {
                    for phaseID in phaseIDs {
                        if let phase = objects[phaseID],
                           (phase["isa"] as? String) == "PBXFrameworksBuildPhase",
                           let files = phase["files"] as? [String] {
                            for bfID in files {
                                if let fName = buildFileToName[bfID] {
                                    frameworks.append(fName)
                                }
                            }
                        }
                    }
                }

                targets.append(XcodeTargetSummary(
                    name: name,
                    productType: productType,
                    bundleIdentifier: bundleID,
                    deploymentTarget: deployTarget,
                    swiftVersion: swiftVer,
                    entitlementsPath: entitlements,
                    infoPlistPath: infoPlist,
                    frameworks: frameworks.sorted()
                ))
            }
        } else {
            warnings.append("OpenStep plist parser could not decode project.pbxproj; falling back to regex inspection.")
            let pattern = "PRODUCT_BUNDLE_IDENTIFIER\\s*=\\s*([^;\\n]+)"
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: rawText, range: NSRange(rawText.startIndex..., in: rawText)),
               let r = Range(match.range(at: 1), in: rawText) {
                let bid = rawText[r].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                targets.append(XcodeTargetSummary(
                    name: xcodeprojURL.deletingPathExtension().lastPathComponent,
                    productType: "com.apple.product-type.application",
                    bundleIdentifier: bid,
                    deploymentTarget: nil,
                    swiftVersion: nil,
                    entitlementsPath: nil,
                    infoPlistPath: nil,
                    frameworks: []
                ))
            }
        }

        if targets.isEmpty {
            warnings.append("No PBXNativeTarget found in \(xcodeprojURL.lastPathComponent).")
        }

        return XcodeProjectSummary(
            projectURL: xcodeprojURL,
            projectName: xcodeprojURL.deletingPathExtension().lastPathComponent,
            targets: targets,
            packages: packages.sorted { $0.name < $1.name },
            referencedFiles: Array(Set(referencedFiles)).sorted(),
            configurations: configNames.isEmpty ? ["Debug", "Release"] : configNames.sorted(),
            warnings: warnings
        )
    }

    public static func inspectWorkspace(at xcworkspaceURL: URL) throws -> XcodeWorkspaceSummary {
        let dataURL = xcworkspaceURL.appendingPathComponent("contents.xcworkspacedata")
        guard FileManager.default.fileExists(atPath: dataURL.path) else {
            throw NSError(domain: "ZXCode.XcodeParser", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Missing contents.xcworkspacedata inside \(xcworkspaceURL.lastPathComponent)."
            ])
        }
        let xmlData = try Data(contentsOf: dataURL)
        let delegate = WorkspaceXMLParserDelegate()
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        parser.parse()
        return XcodeWorkspaceSummary(workspaceURL: xcworkspaceURL, projectReferences: delegate.locations)
    }
}

private final class WorkspaceXMLParserDelegate: NSObject, XMLParserDelegate {
    var locations: [String] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if elementName == "FileRef", let loc = attributeDict["location"] {
            let cleaned = loc.replacingOccurrences(of: "group:", with: "")
                .replacingOccurrences(of: "container:", with: "")
            locations.append(cleaned)
        }
    }
}
