import SwiftUI
import UniformTypeIdentifiers

public struct IPABuilderView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var ipaBuilder: IPABuilderEngine
    @EnvironmentObject var buildEngine: BuildEngine

    @State private var showAppPicker = false
    @State private var showExporter = false
    @State private var exportDocument: BinaryFileDocument?
    @State private var exportFilename = "App-Unsigned.ipa"
    @State private var errorMessage: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Header Banner
                    HStack(spacing: 14) {
                        Image(systemName: "shippingbox.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(theme.palette.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ZXCode IPA Builder")
                                .font(.title2.bold())
                            Text("Inspect compatible precompiled .app bundles and package verified unsigned IPAs locally on iPadOS.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    // Step 1: Select .app Bundle
                    GroupBox("1. Select Precompiled .app Bundle") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Button {
                                    showAppPicker = true
                                } label: {
                                    Label("Browse .app Bundle from Files...", systemImage: "folder")
                                }
                                .buttonStyle(.borderedProminent)

                                if !buildEngine.precompiledAppBundles.isEmpty {
                                    Menu("Workspace .app Bundles (\(buildEngine.precompiledAppBundles.count))") {
                                        ForEach(buildEngine.precompiledAppBundles, id: \.self) { url in
                                            Button(url.lastPathComponent) {
                                                inspect(url: url)
                                            }
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }

                            if let insp = ipaBuilder.currentInspection {
                                Text("Selected: \(insp.appURL.path)")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    // Step 2: Inspection Report
                    if let insp = ipaBuilder.currentInspection {
                        GroupBox("2. Bundle Inspection & Validation") {
                            VStack(alignment: .leading, spacing: 10) {
                                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                                    GridRow { Text("App Name").foregroundStyle(.secondary); Text(insp.appName).bold() }
                                    GridRow { Text("Bundle Identifier").foregroundStyle(.secondary); Text(insp.bundleIdentifier.isEmpty ? "MISSING" : insp.bundleIdentifier).font(.caption.monospaced()) }
                                    GridRow { Text("Version / Build").foregroundStyle(.secondary); Text("\(insp.version) (\(insp.buildNumber))") }
                                    GridRow { Text("Min iOS Version").foregroundStyle(.secondary); Text(insp.minimumOSVersion.isEmpty ? "Unspecified" : insp.minimumOSVersion) }
                                    GridRow { Text("Executable").foregroundStyle(.secondary); Text("\(insp.executableName) (\(insp.executableExists ? "Present" : "MISSING"))") }
                                    GridRow { Text("Mach-O Binary").foregroundStyle(.secondary); Text(insp.machOInfo.summary) }
                                    GridRow { Text("Signature Status").foregroundStyle(.secondary); Text(insp.signatureStatus.descriptionText) }
                                    GridRow { Text("Bundle Size").foregroundStyle(.secondary); Text(StorageManager.formattedBytes(insp.totalSizeBytes)) }
                                }

                                if !insp.frameworks.isEmpty {
                                    Divider()
                                    Text("Embedded Frameworks (\(insp.frameworks.count))").font(.caption.bold())
                                    ForEach(insp.frameworks) { fw in
                                        Text("• \(fw.name) (\(fw.kind)) — Binary: \(fw.hasExecutableBinary ? "OK" : "MISSING")")
                                            .font(.caption2.monospaced())
                                    }
                                }

                                if !insp.entitlementsSummary.isEmpty {
                                    Divider()
                                    Text("Provisioning & Entitlements (Read-Only)").font(.caption.bold())
                                    ForEach(insp.entitlementsSummary, id: \.self) { line in
                                        Text(line).font(.caption2.monospaced())
                                    }
                                }

                                ForEach(insp.infoPlistErrors, id: \.self) { err in
                                    Label(err, systemImage: "xmark.octagon.fill")
                                        .font(.caption)
                                        .foregroundStyle(theme.palette.errorColor)
                                }
                                ForEach(insp.infoPlistWarnings + insp.resourceIssues, id: \.self) { warn in
                                    Label(warn, systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption)
                                        .foregroundStyle(theme.palette.warningColor)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        // Step 3: Build Unsigned IPA
                        GroupBox("3. Unsigned IPA Packaging") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Honest Notice: Packaging an .app into Payload/ inside an .ipa does not compile source code or apply an Apple signature. Installing an unsigned IPA on iPadOS requires a compatible sideloading/signing tool (AltStore, SideStore, Sideloadly, Xcode, or TrollStore).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                HStack {
                                    Button {
                                        buildUnsignedIPA(from: insp.appURL)
                                    } label: {
                                        Label("BUILD UNSIGNED IPA", systemImage: "shippingbox.and.arrow.backward.fill")
                                            .font(.headline)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(!insp.isPackageable || ipaBuilder.isBuilding)

                                    if ipaBuilder.isBuilding {
                                        ProgressView(value: ipaBuilder.progress)
                                            .frame(width: 160)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    // Step 4: Output & Export
                    if let result = ipaBuilder.lastResult {
                        GroupBox("4. Verified IPA Output") {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Archive verified: \(result.ipaURL.lastPathComponent)", systemImage: "checkmark.seal.fill")
                                    .foregroundStyle(theme.palette.successColor)
                                    .font(.subheadline.bold())
                                Text("Size: \(StorageManager.formattedBytes(result.fileSizeBytes)) · Entries: \(result.entryCount) · Duration: \(result.durationMs) ms")
                                    .font(.caption)
                                Text("SHA-256: \(result.sha256Hex)")
                                    .font(.caption2.monospaced())
                                    .textSelection(.enabled)

                                Button {
                                    if let data = try? Data(contentsOf: result.ipaURL) {
                                        exportDocument = BinaryFileDocument(data: data)
                                        exportFilename = result.ipaURL.lastPathComponent
                                        showExporter = true
                                    }
                                } label: {
                                    Label("Export IPA to Files...", systemImage: "square.and.arrow.up")
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    // Logs & History
                    if !ipaBuilder.logs.isEmpty {
                        GroupBox("Packaging Logs") {
                            VStack(alignment: .leading, spacing: 3) {
                                ForEach(ipaBuilder.logs, id: \.self) { log in
                                    Text(log).font(.caption2.monospaced())
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if !ipaBuilder.history.isEmpty {
                        GroupBox("IPA Build History") {
                            ForEach(ipaBuilder.history) { item in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text("\(item.appName) \(item.version)").font(.caption.bold())
                                        Text(item.bundleIdentifier).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(StorageManager.formattedBytes(item.fileSizeBytes)).font(.caption2)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(theme.palette.errorColor).font(.caption)
                    }
                }
                .padding(20)
            }
            .navigationTitle("ZXCode IPA Builder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .frame(minWidth: 740, minHeight: 620)
        .fileImporter(isPresented: $showAppPicker, allowedContentTypes: [UTType.applicationBundle, UTType.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                inspect(url: url)
            }
        }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: UTType(filenameExtension: "ipa") ?? .data,
            defaultFilename: exportFilename
        ) { _ in }
    }

    private func inspect(url: URL) {
        errorMessage = nil
        do {
            _ = try ipaBuilder.inspectAppBundle(at: url)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func buildUnsignedIPA(from appURL: URL) {
        errorMessage = nil
        Task {
            do {
                _ = try await ipaBuilder.buildUnsignedIPA(from: appURL)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

public struct BinaryFileDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.data] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
