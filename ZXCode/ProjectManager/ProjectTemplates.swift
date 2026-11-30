import Foundation

public enum ProjectTemplates {
    public static func createProject(
        name: String,
        kind: ProjectKind,
        bundleIdentifier: String,
        organizationName: String,
        deploymentTarget: String,
        at projectRoot: URL
    ) throws -> ZXProjectConfig {
        let fm = FileManager.default
        try fm.createDirectory(at: projectRoot, withIntermediateDirectories: true)

        let cleanName = sanitizedIdentifier(name)
        var entryFile = "README.md"

        switch kind {
        case .iosSwiftUI:
            entryFile = "\(cleanName)/ContentView.swift"
            try createIOSSwiftUITemplate(
                name: cleanName,
                bundleIdentifier: bundleIdentifier,
                organizationName: organizationName,
                deploymentTarget: deploymentTarget,
                at: projectRoot
            )
        case .iosUIKit:
            entryFile = "\(cleanName)/ViewController.swift"
            try createIOSUIKitTemplate(
                name: cleanName,
                bundleIdentifier: bundleIdentifier,
                organizationName: organizationName,
                deploymentTarget: deploymentTarget,
                at: projectRoot
            )
        case .cConsole:
            entryFile = "src/main.c"
            try createCTemplate(name: cleanName, at: projectRoot)
        case .cppConsole:
            entryFile = "src/main.cpp"
            try createCppTemplate(name: cleanName, at: projectRoot)
        case .webAssembly:
            entryFile = "src/main.wat"
            try createWasmTemplate(name: cleanName, at: projectRoot)
        case .javascript:
            entryFile = "src/index.js"
            try createJavaScriptTemplate(name: cleanName, at: projectRoot)
        case .typescript:
            entryFile = "src/index.ts"
            try createTypeScriptTemplate(name: cleanName, at: projectRoot)
        case .python:
            entryFile = "main.py"
            try createPythonTemplate(name: cleanName, at: projectRoot)
        case .blank, .xcodeProject:
            entryFile = "README.md"
            try write("# \(name)\n\nCreated with ZXCode on iPadOS.\n", to: projectRoot.appendingPathComponent("README.md"))
        }

        let config = ZXProjectConfig(
            name: name,
            kind: kind,
            bundleIdentifier: bundleIdentifier,
            organizationName: organizationName,
            deploymentTarget: deploymentTarget,
            entryFile: entryFile,
            defaultConfiguration: .debug
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let configData = try encoder.encode(config)
        try configData.write(to: projectRoot.appendingPathComponent("zxcode.json"), options: .atomic)
        return config
    }

    private static func createIOSSwiftUITemplate(
        name: String,
        bundleIdentifier: String,
        organizationName: String,
        deploymentTarget: String,
        at root: URL
    ) throws {
        let srcDir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        try write("""
        import SwiftUI

        @main
        struct \(name)App: App {
            var body: some Scene {
                WindowGroup {
                    ContentView()
                }
            }
        }
        """, to: srcDir.appendingPathComponent("\(name)App.swift"))

        try write("""
        import SwiftUI

        struct ContentView: View {
            @State private var counter = 0

            var body: some View {
                NavigationStack {
                    VStack(spacing: 16) {
                        Image(systemName: "swift")
                            .font(.system(size: 48))
                            .foregroundStyle(.blue)
                        Text("Hello from \(name)")
                            .font(.title2.bold())
                        Text("Taps: \\(counter)")
                            .foregroundStyle(.secondary)
                        Button("Increment") {
                            counter += 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding()
                    .navigationTitle("\(name)")
                }
            }
        }
        """, to: srcDir.appendingPathComponent("ContentView.swift"))

        try write(standardInfoPlist(name: name, bundleID: bundleIdentifier, minOS: deploymentTarget),
                  to: srcDir.appendingPathComponent("Info.plist"))

        try write("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        </dict>
        </plist>
        """, to: srcDir.appendingPathComponent("\(name).entitlements"))

        try createAssetCatalog(at: srcDir.appendingPathComponent("Assets.xcassets", isDirectory: true))
        try createMinimalXcodeproj(
            name: name,
            bundleID: bundleIdentifier,
            minOS: deploymentTarget,
            organization: organizationName,
            sourceFiles: ["\(name)App.swift", "ContentView.swift"],
            at: root.appendingPathComponent("\(name).xcodeproj", isDirectory: true)
        )
    }

    private static func createIOSUIKitTemplate(
        name: String,
        bundleIdentifier: String,
        organizationName: String,
        deploymentTarget: String,
        at root: URL
    ) throws {
        let srcDir = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)

        try write("""
        import UIKit

        @main
        class AppDelegate: UIResponder, UIApplicationDelegate {
            func application(
                _ application: UIApplication,
                didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
            ) -> Bool {
                return true
            }
        }
        """, to: srcDir.appendingPathComponent("AppDelegate.swift"))

        try write("""
        import UIKit

        class SceneDelegate: UIResponder, UIWindowSceneDelegate {
            var window: UIWindow?

            func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
                guard let windowScene = scene as? UIWindowScene else { return }
                let window = UIWindow(windowScene: windowScene)
                window.rootViewController = UINavigationController(rootViewController: ViewController())
                self.window = window
                window.makeKeyAndVisible()
            }
        }
        """, to: srcDir.appendingPathComponent("SceneDelegate.swift"))

        try write("""
        import UIKit

        class ViewController: UIViewController {
            private let titleLabel = UILabel()

            override func viewDidLoad() {
                super.viewDidLoad()
                view.backgroundColor = .systemBackground
                title = "\(name)"
                titleLabel.text = "UIKit Ready"
                titleLabel.translatesAutoresizingMaskIntoConstraints = false
                view.addSubview(titleLabel)
                NSLayoutConstraint.activate([
                    titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                    titleLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
                ])
            }
        }
        """, to: srcDir.appendingPathComponent("ViewController.swift"))

        try write(standardInfoPlist(name: name, bundleID: bundleIdentifier, minOS: deploymentTarget),
                  to: srcDir.appendingPathComponent("Info.plist"))
        try createAssetCatalog(at: srcDir.appendingPathComponent("Assets.xcassets", isDirectory: true))
        try createMinimalXcodeproj(
            name: name,
            bundleID: bundleIdentifier,
            minOS: deploymentTarget,
            organization: organizationName,
            sourceFiles: ["AppDelegate.swift", "SceneDelegate.swift", "ViewController.swift"],
            at: root.appendingPathComponent("\(name).xcodeproj", isDirectory: true)
        )
    }

    private static func createCTemplate(name: String, at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("include"), withIntermediateDirectories: true)

        try write("""
        #ifndef MATH_UTILS_H
        #define MATH_UTILS_H

        #define GREETING "ZXCode C99 -> WASI WebAssembly"

        int fibonacci(int n) {
            if (n <= 1) return n;
            return fibonacci(n - 1) + fibonacci(n - 2);
        }

        #endif
        """, to: root.appendingPathComponent("include/math_utils.h"))

        try write("""
        #include <stdio.h>
        #include "../include/math_utils.h"

        int main() {
            printf("Running %s (%s)\\n", "\(name)", GREETING);
            for (int i = 0; i < 8; i = i + 1) {
                printf("fib(%d) = %d\\n", i, fibonacci(i));
            }
            return 0;
        }
        """, to: root.appendingPathComponent("src/main.c"))
    }

    private static func createCppTemplate(name: String, at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)

        try write("""
        #include <iostream>
        #include <string>
        #include <vector>

        class Counter {
        public:
            int value = 0;
            void add(int delta) {
                value = value + delta;
            }
        };

        int main() {
            Counter c;
            for (int i = 1; i <= 5; i = i + 1) {
                c.add(i);
            }
            std::cout << "Project: \(name)" << std::endl;
            std::cout << "Sum 1..5 = " << c.value << std::endl;
            return 0;
        }
        """, to: root.appendingPathComponent("src/main.cpp"))
    }

    private static func createWasmTemplate(name: String, at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)

        try write("""
        (module
          (import "wasi_snapshot_preview1" "fd_write"
            (func $fd_write (param i32 i32 i32 i32) (result i32)))
          (memory (export "memory") 1)
          (data (i32.const 8) "Hello from \(name) on WasmKit WASI!\\n")

          (func $main (export "_start")
            (i32.store (i32.const 0) (i32.const 8))
            (i32.store (i32.const 4) (i32.const 39))
            (drop (call $fd_write
              (i32.const 1)
              (i32.const 0)
              (i32.const 1)
              (i32.const 128)))
          )
        )
        """, to: root.appendingPathComponent("src/main.wat"))
    }

    private static func createJavaScriptTemplate(name: String, at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)

        try write("""
        function greet(target) {
          return `Hello from ${target} running in JavaScriptCore!`;
        }

        const squares = [1, 2, 3, 4, 5].map((n) => n * n);
        console.log(greet("\(name)"));
        console.log("Squares:", squares.join(", "));
        """, to: root.appendingPathComponent("src/index.js"))

        try write("""
        {
          "name": "\(name.lowercased())",
          "version": "1.0.0",
          "main": "src/index.js"
        }
        """, to: root.appendingPathComponent("package.json"))
    }

    private static func createTypeScriptTemplate(name: String, at root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("src"), withIntermediateDirectories: true)

        try write("""
        interface TaskSummary {
          title: string;
          steps: number;
        }

        function formatSummary(item: TaskSummary): string {
          return `${item.title} (${item.steps} steps)`;
        }

        const summary: TaskSummary = { title: "\(name)", steps: 4 };
        console.log("TypeScript compiled & running:", formatSummary(summary));
        """, to: root.appendingPathComponent("src/index.ts"))
    }

    private static func createPythonTemplate(name: String, at root: URL) throws {
        try write("""
        def factorial(n):
            if n <= 1:
                return 1
            return n * factorial(n - 1)

        def main():
            name = "\(name)"
            results = [factorial(i) for i in range(1, 7)]
            print(f"Running {name} in ZXCode Python 3 VM")
            for idx, val in enumerate(results, start=1):
                print(f"  {idx}! = {val}")

        main()
        """, to: root.appendingPathComponent("main.py"))
    }

    private static func standardInfoPlist(name: String, bundleID: String, minOS: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>CFBundleDisplayName</key>
            <string>\(name)</string>
            <key>CFBundleExecutable</key>
            <string>\(name)</string>
            <key>CFBundleIdentifier</key>
            <string>\(bundleID)</string>
            <key>CFBundleName</key>
            <string>\(name)</string>
            <key>CFBundlePackageType</key>
            <string>APPL</string>
            <key>CFBundleShortVersionString</key>
            <string>1.0</string>
            <key>CFBundleVersion</key>
            <string>1</string>
            <key>MinimumOSVersion</key>
            <string>\(minOS)</string>
            <key>UIDeviceFamily</key>
            <array>
                <integer>1</integer>
                <integer>2</integer>
            </array>
        </dict>
        </plist>
        """
    }

    private static func createAssetCatalog(at dir: URL) throws {
        let fm = FileManager.default
        let appIcon = dir.appendingPathComponent("AppIcon.appiconset", isDirectory: true)
        let accent = dir.appendingPathComponent("AccentColor.colorset", isDirectory: true)
        try fm.createDirectory(at: appIcon, withIntermediateDirectories: true)
        try fm.createDirectory(at: accent, withIntermediateDirectories: true)
        try write("""
        {
          "info" : { "author" : "xcode", "version" : 1 }
        }
        """, to: dir.appendingPathComponent("Contents.json"))
        try write("""
        {
          "images" : [
            { "idiom" : "universal", "platform" : "ios", "size" : "1024x1024" }
          ],
          "info" : { "author" : "xcode", "version" : 1 }
        }
        """, to: appIcon.appendingPathComponent("Contents.json"))
        try write("""
        {
          "colors" : [ { "idiom" : "universal" } ],
          "info" : { "author" : "xcode", "version" : 1 }
        }
        """, to: accent.appendingPathComponent("Contents.json"))
    }

    private static func createMinimalXcodeproj(
        name: String,
        bundleID: String,
        minOS: String,
        organization: String,
        sourceFiles: [String],
        at xcodeprojDir: URL
    ) throws {
        try FileManager.default.createDirectory(at: xcodeprojDir, withIntermediateDirectories: true)
        let fileRefs = sourceFiles.enumerated().map { idx, file in
            let refID = String(format: "AA000000000000000000%04d", idx + 1)
            return "\t\t\(refID) /* \(file) */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = \(file); sourceTree = \"<group>\"; };"
        }.joined(separator: "\n")

        let pbx = """
        // !$*UTF8*$!
        {
        \tarchiveVersion = 1;
        \tclasses = {
        \t};
        \tobjectVersion = 56;
        \tobjects = {
        \(fileRefs)
        \t\tBB0000000000000000000001 /* \(name) */ = {
        \t\t\tisa = PBXNativeTarget;
        \t\t\tbuildConfigurationList = CC0000000000000000000001;
        \t\t\tbuildPhases = (DD0000000000000000000001);
        \t\t\tname = \(name);
        \t\t\tproductName = \(name);
        \t\t\tproductType = "com.apple.product-type.application";
        \t\t};
        \t\tCC0000000000000000000001 = {
        \t\t\tisa = XCConfigurationList;
        \t\t\tbuildConfigurations = (EE0000000000000000000001, EE0000000000000000000002);
        \t\t\tdefaultConfigurationName = Release;
        \t\t};
        \t\tDD0000000000000000000001 = {
        \t\t\tisa = PBXFrameworksBuildPhase;
        \t\t\tfiles = ();
        \t\t};
        \t\tEE0000000000000000000001 /* Debug */ = {
        \t\t\tisa = XCBuildConfiguration;
        \t\t\tbuildSettings = {
        \t\t\t\tINFOPLIST_FILE = \(name)/Info.plist;
        \t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = \(minOS);
        \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = \(bundleID);
        \t\t\t\tSWIFT_VERSION = 6.0;
        \t\t\t};
        \t\t\tname = Debug;
        \t\t};
        \t\tEE0000000000000000000002 /* Release */ = {
        \t\t\tisa = XCBuildConfiguration;
        \t\t\tbuildSettings = {
        \t\t\t\tINFOPLIST_FILE = \(name)/Info.plist;
        \t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = \(minOS);
        \t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = \(bundleID);
        \t\t\t\tSWIFT_VERSION = 6.0;
        \t\t\t};
        \t\t\tname = Release;
        \t\t};
        \t\tFF0000000000000000000001 = {
        \t\t\tisa = PBXProject;
        \t\t\tattributes = { ORGANIZATIONNAME = "\(organization)"; };
        \t\t\ttargets = (BB0000000000000000000001);
        \t\t};
        \t};
        \trootObject = FF0000000000000000000001;
        }
        """
        try write(pbx, to: xcodeprojDir.appendingPathComponent("project.pbxproj"))
    }

    private static func sanitizedIdentifier(_ raw: String) -> String {
        let allowed = raw.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        if let first = allowed.first, first.isNumber {
            return "App\(allowed)"
        }
        return allowed.isEmpty ? "ZXProject" : allowed
    }

    private static func write(_ content: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }
}
