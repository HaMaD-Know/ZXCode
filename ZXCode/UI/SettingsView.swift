import SwiftUI

public struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var storage: StorageManager
    @EnvironmentObject var git: GitService
    @EnvironmentObject var ai: AIAgentController

    @State private var selectedAIProvider: AIProviderKind = .openAI
    @State private var apiKeyInput = ""
    @State private var statusBanner: String?

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section("Appearance & Editor") {
                    Picker("Theme", selection: $theme.themeMode) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Stepper("Font Size: \(Int(theme.editorFontSize)) pt", value: $theme.editorFontSize, in: 10...26, step: 1)
                    Stepper("Tab Width: \(theme.tabWidth) spaces", value: $theme.tabWidth, in: 2...8, step: 2)
                    Toggle("Word Wrap", isOn: $theme.wordWrap)
                    Toggle("Auto-Close Brackets & Quotes", isOn: $theme.autoClosePairs)
                }

                Section("AI Providers (Keychain Secured)") {
                    Picker("Provider", selection: $selectedAIProvider) {
                        ForEach(AIProviderKind.allCases) { kind in
                            Text(kind.rawValue).tag(kind)
                        }
                    }
                    SecureField("Enter API Key (stored in iOS Keychain)...", text: $apiKeyInput)
                    HStack {
                        Button("Save Key to Keychain") {
                            do {
                                try KeychainStore.shared.setSecret(apiKeyInput, forKey: selectedAIProvider.keychainAccountKey)
                                apiKeyInput = ""
                                statusBanner = "Saved key for \(selectedAIProvider.rawValue) in Keychain."
                            } catch {
                                statusBanner = error.localizedDescription
                            }
                        }
                        .buttonStyle(.borderedProminent)

                        Button("Clear Key", role: .destructive) {
                            try? KeychainStore.shared.deleteSecret(forKey: selectedAIProvider.keychainAccountKey)
                            statusBanner = "Removed key for \(selectedAIProvider.rawValue)."
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Section("Git Author Configuration") {
                    TextField("Author Name", text: $git.authorName)
                    TextField("Author Email", text: $git.authorEmail)
                        .autocapitalization(.none)
                }

                Section("Local Storage & Cache") {
                    LabeledContent("Projects Folder Size", value: StorageManager.formattedBytes(storage.summary.projectsBytes))
                    LabeledContent("Temp Build Cache", value: StorageManager.formattedBytes(storage.summary.tempBuildBytes))
                    LabeledContent("Available iPad Storage", value: StorageManager.formattedBytes(storage.summary.availableDeviceBytes))
                    Button("Clean Temporary Build Cache") {
                        let freed = (try? storage.cleanTemporaryBuildCache()) ?? 0
                        statusBanner = "Freed \(StorageManager.formattedBytes(freed)) of temporary build files. User projects untouched."
                    }
                }

                if let statusBanner {
                    Section {
                        Text(statusBanner).font(.caption).foregroundStyle(theme.palette.accent)
                    }
                }
            }
            .navigationTitle("ZXCode Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 620, minHeight: 560)
    }
}

public struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("ZXCode 1.0")
                        .font(.largeTitle.bold())
                    Text("Native iPadOS IDE & Unsigned IPA Builder (ARM64)")
                        .font(.headline)
                        .foregroundStyle(.secondary)

                    Divider()

                    Text("Local-First Guarantees")
                        .font(.headline)
                    Text("""
                    • Zero runtime dependency on remote Macs, cloud compilers, or external terminal servers.
                    • All local compilers (C99 -> WASI .wasm, WasmKit 0.5.0, C++, JavaScriptCore/TS, Python 3 VM), Git (libgit2 via SwiftGitX), and IPA packaging (ZIPFoundation) run directly on your iPad.
                    • API keys for optional AI providers are stored exclusively in the iPadOS Keychain and never logged.
                    """)
                    .font(.callout)

                    Divider()

                    Text("Honest iPadOS Platform Boundaries")
                        .font(.headline)
                    Text("""
                    • Native iOS SDK linking (SwiftUI/UIKit binaries) requires Apple's proprietary macOS Xcode toolchain and iPhoneOS SDK, which cannot legally be bundled inside an iPadOS application.
                    • ZXCode IPA Builder packages compatible precompiled .app bundles into verified unsigned IPAs without forging Apple signatures.
                    """)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                .padding(24)
            }
            .navigationTitle("About ZXCode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 560, minHeight: 460)
    }
}
