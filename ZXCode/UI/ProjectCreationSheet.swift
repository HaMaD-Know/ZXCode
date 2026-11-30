import SwiftUI

public struct ProjectCreationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var theme: ThemeManager
    @EnvironmentObject var projectManager: ProjectManager
    @EnvironmentObject var gitService: GitService

    @State private var selectedKind: ProjectKind = .cConsole
    @State private var projectName = "MyZXApp"
    @State private var organizationName = "Developer"
    @State private var bundlePrefix = "com.example"
    @State private var deploymentTarget = "18.0"
    @State private var initializeGit = true

    private let selectableTemplates: [ProjectKind] = [
        .iosSwiftUI, .iosUIKit, .cConsole, .cppConsole, .webAssembly, .javascript, .typescript, .python, .blank
    ]

    public init() {}

    private var computedBundleID: String {
        let clean = projectName.lowercased().filter { $0.isLetter || $0.isNumber }
        return "\(bundlePrefix).\(clean.isEmpty ? "app" : clean)"
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Choose a Template")
                            .font(.headline)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12)], spacing: 12) {
                            ForEach(selectableTemplates) { kind in
                                Button {
                                    selectedKind = kind
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Image(systemName: kind.iconName)
                                                .font(.title2)
                                                .foregroundStyle(selectedKind == kind ? .white : theme.palette.accent)
                                            Spacer()
                                            if kind.supportsLocalExecution {
                                                Text("Runs on iPad")
                                                    .font(.caption2.weight(.medium))
                                                    .padding(.horizontal, 6)
                                                    .padding(.vertical, 2)
                                                    .background(Color.green.opacity(0.22))
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        Text(kind.rawValue)
                                            .font(.subheadline.weight(.semibold))
                                        Text(kind.subtitle)
                                            .font(.caption2)
                                            .opacity(0.8)
                                            .lineLimit(2)
                                    }
                                    .padding(12)
                                    .frame(maxWidth: .infinity, minHeight: 105, alignment: .topLeading)
                                    .background(selectedKind == kind ? theme.palette.accent : theme.palette.cardBackground)
                                    .foregroundStyle(selectedKind == kind ? .white : theme.palette.primaryText)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(selectedKind == kind ? theme.palette.accent : theme.palette.border, lineWidth: 1)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Divider()

                        Text("Project Options")
                            .font(.headline)

                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                            GridRow {
                                Text("Product Name").foregroundStyle(.secondary)
                                TextField("MyApp", text: $projectName)
                                    .textFieldStyle(.roundedBorder)
                            }
                            GridRow {
                                Text("Organization").foregroundStyle(.secondary)
                                TextField("Developer", text: $organizationName)
                                    .textFieldStyle(.roundedBorder)
                            }
                            GridRow {
                                Text("Org Identifier").foregroundStyle(.secondary)
                                TextField("com.example", text: $bundlePrefix)
                                    .textFieldStyle(.roundedBorder)
                                    .autocapitalization(.none)
                            }
                            GridRow {
                                Text("Bundle Identifier").foregroundStyle(.secondary)
                                Text(computedBundleID)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            GridRow {
                                Text("iOS Target").foregroundStyle(.secondary)
                                Picker("", selection: $deploymentTarget) {
                                    Text("iOS 17.0").tag("17.0")
                                    Text("iOS 18.0").tag("18.0")
                                    Text("iOS 26.0").tag("26.0")
                                }
                                .pickerStyle(.segmented)
                                .frame(maxWidth: 260)
                            }
                        }

                        Toggle("Create local Git repository", isOn: $initializeGit)
                    }
                    .padding(20)
                }

                Divider()

                HStack {
                    Button("Cancel") { dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Create Project") {
                        createProject()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(16)
            }
            .navigationTitle("New ZXCode Project")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(minWidth: 680, minHeight: 560)
    }

    private func createProject() {
        do {
            let trimmed = projectName.trimmingCharacters(in: .whitespacesAndNewlines)
            let project = try projectManager.createProject(
                name: trimmed,
                kind: selectedKind,
                bundleIdentifier: computedBundleID,
                organizationName: organizationName,
                deploymentTarget: deploymentTarget
            )
            if initializeGit {
                try? gitService.initRepository(at: project.rootURL)
            }
            dismiss()
            appState.openProject(project)
        } catch {
            appState.alertErrorMessage = error.localizedDescription
        }
    }
}
