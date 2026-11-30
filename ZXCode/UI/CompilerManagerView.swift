import SwiftUI

public struct CompilerManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager

    @State private var isTesting = false

    public init() {}

    public var body: some View {
        let registry = appState.compilerRegistry
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("Verify every local compiler and runtime directly on this iPad (ARM64, zero remote servers).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button {
                            isTesting = true
                            Task {
                                await registry.runAllSelfTests()
                                isTesting = false
                            }
                        } label: {
                            if isTesting {
                                ProgressView().controlSize(.small)
                            } else {
                                Label("Run Self-Tests", systemImage: "play.circle.fill")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isTesting)
                    }
                }

                ForEach(registry.allInfos) { mod in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(mod.name).font(.headline)
                            Spacer()
                            if let res = registry.selfTestResults[mod.id] {
                                Label(res.passed ? "Verified" : "Failed", systemImage: res.passed ? "checkmark.seal.fill" : "xmark.seal.fill")
                                    .font(.caption.bold())
                                    .foregroundStyle(res.passed ? theme.palette.successColor : theme.palette.errorColor)
                            }
                        }
                        Text("\(mod.version) · \(mod.license) · \(mod.memoryFootprint)")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 6) {
                            badge("ARM64", active: mod.arm64Supported)
                            badge("iPadOS", active: mod.iPadOSCompatible)
                            badge("JIT-Free", active: mod.jitFree)
                            badge(mod.executionMode, active: true)
                        }

                        Text(mod.limitationsNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if let res = registry.selfTestResults[mod.id] {
                            Text(res.summary)
                                .font(.caption2.monospaced())
                                .foregroundStyle(res.passed ? theme.palette.successColor : theme.palette.errorColor)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .navigationTitle("Compiler Manager")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(minWidth: 740, minHeight: 580)
    }

    private func badge(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(active ? Color.blue.opacity(0.16) : Color.gray.opacity(0.2))
            .clipShape(Capsule())
    }
}
