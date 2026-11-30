import SwiftUI

public struct IDECommandActions {
    public var build: () -> Void = {}
    public var run: () -> Void = {}
    public var stop: () -> Void = {}
    public var save: () -> Void = {}
    public var closeTab: () -> Void = {}
    public var findInFile: () -> Void = {}
    public var findInWorkspace: () -> Void = {}
    public var quickOpen: () -> Void = {}
    public var newFile: () -> Void = {}
    public var toggleNavigator: () -> Void = {}
    public var toggleInspector: () -> Void = {}
    public var toggleBottomPanel: () -> Void = {}
    public var openIPABuilder: () -> Void = {}

    public init() {}
}

private struct IDECommandActionsKey: FocusedValueKey {
    typealias Value = IDECommandActions
}

public extension FocusedValues {
    var ideActions: IDECommandActions? {
        get { self[IDECommandActionsKey.self] }
        set { self[IDECommandActionsKey.self] = newValue }
    }
}

public struct ZXCodeCommands: Commands {
    @FocusedValue(\.ideActions) private var actions

    public init() {}

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New File") { actions?.newFile() }
                .keyboardShortcut("n", modifiers: .command)
            Button("Save File") { actions?.save() }
                .keyboardShortcut("s", modifiers: .command)
            Button("Close Tab") { actions?.closeTab() }
                .keyboardShortcut("w", modifiers: .command)
        }

        CommandMenu("Navigate") {
            Button("Quick Open...") { actions?.quickOpen() }
                .keyboardShortcut("p", modifiers: .command)
            Button("Find in File") { actions?.findInFile() }
                .keyboardShortcut("f", modifiers: .command)
            Button("Find in Workspace") { actions?.findInWorkspace() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
        }

        CommandMenu("Product") {
            Button("Build") { actions?.build() }
                .keyboardShortcut("b", modifiers: .command)
            Button("Run") { actions?.run() }
                .keyboardShortcut("r", modifiers: .command)
            Button("Stop") { actions?.stop() }
                .keyboardShortcut(".", modifiers: .command)
            Divider()
            Button("ZXCode IPA Builder") { actions?.openIPABuilder() }
                .keyboardShortcut("i", modifiers: [.command, .shift])
        }

        CommandMenu("View") {
            Button("Toggle Navigator") { actions?.toggleNavigator() }
                .keyboardShortcut("0", modifiers: .command)
            Button("Toggle Inspector") { actions?.toggleInspector() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            Button("Toggle Debug & Build Console") { actions?.toggleBottomPanel() }
                .keyboardShortcut("y", modifiers: [.command, .shift])
        }
    }
}
