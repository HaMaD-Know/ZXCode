import SwiftUI
import UIKit

public struct IDEThemePalette: Sendable {
    public let mode: AppThemeMode
    public let windowBackground: Color
    public let sidebarBackground: Color
    public let editorBackground: Color
    public let gutterBackground: Color
    public let toolbarBackground: Color
    public let cardBackground: Color
    public let border: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let accent: Color
    public let errorColor: Color
    public let warningColor: Color
    public let successColor: Color

    // UIKit editor colors
    public let uiEditorBackground: UIColor
    public let uiGutterBackground: UIColor
    public let uiGutterText: UIColor
    public let uiCurrentLineBackground: UIColor
    public let uiPlainText: UIColor
    public let uiKeyword: UIColor
    public let uiType: UIColor
    public let uiString: UIColor
    public let uiNumber: UIColor
    public let uiComment: UIColor
    public let uiAttribute: UIColor
    public let uiFunction: UIColor
    public let uiPreprocessor: UIColor
    public let uiTag: UIColor
    public let uiSelectionMatch: UIColor

    public static let dark = IDEThemePalette(
        mode: .dark,
        windowBackground: Color(red: 0.10, green: 0.105, blue: 0.12),
        sidebarBackground: Color(red: 0.135, green: 0.14, blue: 0.16),
        editorBackground: Color(red: 0.118, green: 0.122, blue: 0.135),
        gutterBackground: Color(red: 0.102, green: 0.106, blue: 0.118),
        toolbarBackground: Color(red: 0.155, green: 0.162, blue: 0.185),
        cardBackground: Color(red: 0.17, green: 0.18, blue: 0.205),
        border: Color.white.opacity(0.10),
        primaryText: Color(red: 0.92, green: 0.93, blue: 0.96),
        secondaryText: Color(red: 0.62, green: 0.65, blue: 0.72),
        accent: Color(red: 0.23, green: 0.51, blue: 0.965),
        errorColor: Color(red: 0.98, green: 0.34, blue: 0.36),
        warningColor: Color(red: 0.97, green: 0.76, blue: 0.24),
        successColor: Color(red: 0.24, green: 0.82, blue: 0.52),
        uiEditorBackground: UIColor(red: 0.118, green: 0.122, blue: 0.135, alpha: 1.0),
        uiGutterBackground: UIColor(red: 0.102, green: 0.106, blue: 0.118, alpha: 1.0),
        uiGutterText: UIColor(red: 0.45, green: 0.48, blue: 0.55, alpha: 1.0),
        uiCurrentLineBackground: UIColor(white: 1.0, alpha: 0.045),
        uiPlainText: UIColor(red: 0.89, green: 0.91, blue: 0.95, alpha: 1.0),
        uiKeyword: UIColor(red: 0.99, green: 0.42, blue: 0.67, alpha: 1.0),
        uiType: UIColor(red: 0.39, green: 0.82, blue: 0.97, alpha: 1.0),
        uiString: UIColor(red: 0.99, green: 0.52, blue: 0.41, alpha: 1.0),
        uiNumber: UIColor(red: 0.82, green: 0.75, blue: 0.42, alpha: 1.0),
        uiComment: UIColor(red: 0.48, green: 0.54, blue: 0.60, alpha: 1.0),
        uiAttribute: UIColor(red: 0.77, green: 0.58, blue: 0.98, alpha: 1.0),
        uiFunction: UIColor(red: 0.41, green: 0.76, blue: 0.65, alpha: 1.0),
        uiPreprocessor: UIColor(red: 0.99, green: 0.64, blue: 0.30, alpha: 1.0),
        uiTag: UIColor(red: 0.44, green: 0.74, blue: 0.98, alpha: 1.0),
        uiSelectionMatch: UIColor(red: 0.25, green: 0.52, blue: 0.95, alpha: 0.28)
    )

    public static let light = IDEThemePalette(
        mode: .light,
        windowBackground: Color(red: 0.95, green: 0.955, blue: 0.97),
        sidebarBackground: Color(red: 0.925, green: 0.93, blue: 0.95),
        editorBackground: Color(red: 0.99, green: 0.99, blue: 1.0),
        gutterBackground: Color(red: 0.96, green: 0.965, blue: 0.975),
        toolbarBackground: Color(red: 0.91, green: 0.918, blue: 0.938),
        cardBackground: Color.white,
        border: Color.black.opacity(0.11),
        primaryText: Color(red: 0.11, green: 0.12, blue: 0.15),
        secondaryText: Color(red: 0.40, green: 0.43, blue: 0.50),
        accent: Color(red: 0.14, green: 0.42, blue: 0.90),
        errorColor: Color(red: 0.82, green: 0.16, blue: 0.20),
        warningColor: Color(red: 0.78, green: 0.50, blue: 0.04),
        successColor: Color(red: 0.11, green: 0.58, blue: 0.34),
        uiEditorBackground: UIColor(red: 0.99, green: 0.99, blue: 1.0, alpha: 1.0),
        uiGutterBackground: UIColor(red: 0.96, green: 0.965, blue: 0.975, alpha: 1.0),
        uiGutterText: UIColor(red: 0.52, green: 0.55, blue: 0.62, alpha: 1.0),
        uiCurrentLineBackground: UIColor(white: 0.0, alpha: 0.04),
        uiPlainText: UIColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1.0),
        uiKeyword: UIColor(red: 0.68, green: 0.11, blue: 0.45, alpha: 1.0),
        uiType: UIColor(red: 0.09, green: 0.41, blue: 0.59, alpha: 1.0),
        uiString: UIColor(red: 0.77, green: 0.16, blue: 0.11, alpha: 1.0),
        uiNumber: UIColor(red: 0.11, green: 0.21, blue: 0.78, alpha: 1.0),
        uiComment: UIColor(red: 0.42, green: 0.47, blue: 0.53, alpha: 1.0),
        uiAttribute: UIColor(red: 0.45, green: 0.22, blue: 0.68, alpha: 1.0),
        uiFunction: UIColor(red: 0.18, green: 0.46, blue: 0.40, alpha: 1.0),
        uiPreprocessor: UIColor(red: 0.55, green: 0.30, blue: 0.06, alpha: 1.0),
        uiTag: UIColor(red: 0.09, green: 0.38, blue: 0.66, alpha: 1.0),
        uiSelectionMatch: UIColor(red: 0.14, green: 0.42, blue: 0.90, alpha: 0.18)
    )
}

@MainActor
public final class ThemeManager: ObservableObject {
    @Published public var themeMode: AppThemeMode {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: "zxcode.themeMode") }
    }
    @Published public var editorFontSize: Double {
        didSet { UserDefaults.standard.set(editorFontSize, forKey: "zxcode.fontSize") }
    }
    @Published public var tabWidth: Int {
        didSet { UserDefaults.standard.set(tabWidth, forKey: "zxcode.tabWidth") }
    }
    @Published public var wordWrap: Bool {
        didSet { UserDefaults.standard.set(wordWrap, forKey: "zxcode.wordWrap") }
    }
    @Published public var showInvisibles: Bool {
        didSet { UserDefaults.standard.set(showInvisibles, forKey: "zxcode.showInvisibles") }
    }
    @Published public var autoClosePairs: Bool {
        didSet { UserDefaults.standard.set(autoClosePairs, forKey: "zxcode.autoClosePairs") }
    }

    public var palette: IDEThemePalette {
        themeMode == .dark ? .dark : .light
    }

    public var colorScheme: ColorScheme {
        themeMode == .dark ? .dark : .light
    }

    public var editorUIFont: UIFont {
        UIFont.monospacedSystemFont(ofSize: CGFloat(editorFontSize), weight: .regular)
    }

    public init() {
        let rawMode = UserDefaults.standard.string(forKey: "zxcode.themeMode") ?? AppThemeMode.dark.rawValue
        self.themeMode = AppThemeMode(rawValue: rawMode) ?? .dark

        let savedSize = UserDefaults.standard.double(forKey: "zxcode.fontSize")
        self.editorFontSize = savedSize > 8 ? savedSize : 14.0

        let savedTab = UserDefaults.standard.integer(forKey: "zxcode.tabWidth")
        self.tabWidth = savedTab > 0 ? savedTab : 4

        self.wordWrap = UserDefaults.standard.object(forKey: "zxcode.wordWrap") as? Bool ?? false
        self.showInvisibles = UserDefaults.standard.object(forKey: "zxcode.showInvisibles") as? Bool ?? false
        self.autoClosePairs = UserDefaults.standard.object(forKey: "zxcode.autoClosePairs") as? Bool ?? true
    }
}
