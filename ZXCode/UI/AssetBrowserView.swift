import SwiftUI
import UniformTypeIdentifiers
import PDFKit
import AVFoundation

public struct AssetBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var assetManager: AssetManagerEngine
    @EnvironmentObject var projectManager: ProjectManager

    @State private var selectedAsset: ProjectAssetItem?
    @State private var showImporter = false
    @State private var showAppIconPicker = false
    @State private var renameText = ""
    @State private var showRenameAlert = false

    public init() {}

    public var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    HStack {
                        Button { showImporter = true } label: {
                            Label("Import Asset", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        if let catalog = assetManager.catalogFolders.first {
                            Button { showAppIconPicker = true } label: {
                                Label("Set AppIcon", systemImage: "app.badge")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help("Updates \(catalog.lastPathComponent)/AppIcon.appiconset")
                        }
                        Spacer()
                    }
                    .padding(10)

                    List(assetManager.assets, selection: $selectedAsset) { asset in
                        HStack(spacing: 10) {
                            Image(systemName: asset.kind.iconName)
                                .foregroundStyle(theme.palette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(asset.name).font(.subheadline.weight(.medium))
                                Text(asset.detailSummary).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .tag(asset)
                        .contextMenu {
                            Button("Rename") {
                                selectedAsset = asset
                                renameText = asset.name
                                showRenameAlert = true
                            }
                            Button("Delete", role: .destructive) {
                                try? projectManager.deleteItem(at: asset.url)
                                assetManager.scanAssets(in: projectManager.activeProject?.rootURL, indexedFiles: projectManager.allIndexedFiles)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
                .frame(width: 310)

                Divider()

                // Preview Pane
                VStack(spacing: 16) {
                    if let asset = selectedAsset {
                        Text(asset.name).font(.headline)
                        assetPreview(for: asset)
                            .frame(maxWidth: .infinity, maxHeight: 360)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Kind: \(asset.kind.rawValue)")
                            Text("Relative Path: \(asset.relativePath)")
                            Text("Details: \(asset.detailSummary)")
                        }
                        .font(.caption.monospaced())
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(theme.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        ContentUnavailableView("Select an Asset", systemImage: "photo.on.rectangle.angled", description: Text("Supports PNG, JPEG, SVG, PDF, Fonts, Audio, Video, JSON, XML, and .xcassets."))
                    }
                    Spacer()
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Asset Browser")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image, .pdf, .audio, .movie, .font, .json, .xml]) { result in
            if case .success(let urls) = result, let src = urls.first, let root = projectManager.activeProject?.rootURL {
                _ = try? assetManager.importAsset(from: src, into: root.appendingPathComponent("Assets"), projectManager: projectManager)
                assetManager.scanAssets(in: root, indexedFiles: projectManager.allIndexedFiles)
            }
        }
        .fileImporter(isPresented: $showAppIconPicker, allowedContentTypes: [.png]) { result in
            if case .success(let urls) = result, let img = urls.first, let cat = assetManager.catalogFolders.first {
                try? assetManager.updateAppIcon(from: img, in: cat, projectManager: projectManager)
                assetManager.scanAssets(in: projectManager.activeProject?.rootURL, indexedFiles: projectManager.allIndexedFiles)
            }
        }
        .alert("Rename Asset", isPresented: $showRenameAlert) {
            TextField("File name", text: $renameText)
            Button("Rename") {
                if let asset = selectedAsset, !renameText.isEmpty {
                    _ = try? projectManager.renameItem(at: asset.url, to: renameText)
                    assetManager.scanAssets(in: projectManager.activeProject?.rootURL, indexedFiles: projectManager.allIndexedFiles)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func assetPreview(for asset: ProjectAssetItem) -> some View {
        switch asset.kind {
        case .image:
            if let uiImage = UIImage(contentsOfFile: asset.url.path) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        case .pdf:
            PDFKitPreview(url: asset.url)
        case .data, .svg:
            ScrollView {
                Text((try? String(contentsOf: asset.url, encoding: .utf8)) ?? "Unable to read text")
                    .font(.caption.monospaced())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(theme.palette.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .font:
            VStack(spacing: 8) {
                Text("Aa Bb Cc 0123456789")
                    .font(.system(size: 28, design: .monospaced))
                Text("Font asset inspected: \(asset.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .audio, .video:
            VStack(spacing: 8) {
                Image(systemName: asset.kind == .audio ? "waveform.circle.fill" : "film.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(theme.palette.accent)
                Text(asset.name).font(.caption)
            }
        case .catalog:
            Image(systemName: "folder.badge.gearshape").font(.system(size: 48))
        }
    }
}

private struct PDFKitPreview: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }
    func updateUIView(_ uiView: PDFView, context: Context) {
        uiView.document = PDFDocument(url: url)
    }
}
