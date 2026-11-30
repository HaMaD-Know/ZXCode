import Foundation

public enum SourceLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case swift = "Swift"
    case objectiveC = "Objective-C"
    case c = "C"
    case cpp = "C++"
    case javascript = "JavaScript"
    case typescript = "TypeScript"
    case python = "Python"
    case html = "HTML"
    case css = "CSS"
    case json = "JSON"
    case xml = "XML"
    case yaml = "YAML"
    case lua = "Lua"
    case rust = "Rust"
    case kotlin = "Kotlin"
    case wat = "WebAssembly Text"
    case shell = "Shell"
    case markdown = "Markdown"
    case plainText = "Plain Text"

    public var id: String { rawValue }

    public var lineCommentPrefix: String? {
        switch self {
        case .swift, .objectiveC, .c, .cpp, .javascript, .typescript, .rust, .kotlin:
            return "//"
        case .python, .yaml, .shell:
            return "#"
        case .lua:
            return "--"
        case .wat:
            return ";;"
        case .html, .css, .json, .xml, .markdown, .plainText:
            return nil
        }
    }

    public var blockCommentDelimiters: (String, String)? {
        switch self {
        case .swift, .objectiveC, .c, .cpp, .javascript, .typescript, .css, .rust, .kotlin:
            return ("/*", "*/")
        case .html, .xml:
            return ("<!--", "-->")
        case .lua:
            return ("--[[", "]]")
        case .wat:
            return ("(;", ";)")
        default:
            return nil
        }
    }

    public var usesIndentationFolding: Bool {
        self == .python || self == .yaml
    }

    public var isMarkup: Bool {
        self == .html || self == .xml
    }

    public static func detect(for url: URL, content: String? = nil) -> SourceLanguage {
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent.lowercased()

        switch ext {
        case "swift": return .swift
        case "m", "mm": return .objectiveC
        case "c": return .c
        case "h":
            if let content, content.contains("@interface") || content.contains("@import") || content.contains("#import") {
                return .objectiveC
            }
            if let content, content.contains("class ") || content.contains("namespace ") || content.contains("std::") {
                return .cpp
            }
            return .c
        case "cpp", "cc", "cxx", "hpp", "hxx": return .cpp
        case "js", "mjs", "cjs", "jsx": return .javascript
        case "ts", "mts", "cts", "tsx": return .typescript
        case "py", "pyw": return .python
        case "html", "htm": return .html
        case "css", "scss": return .css
        case "json", "xcworkspacedata", "pbxproj":
            return ext == "json" ? .json : (ext == "pbxproj" ? .plainText : .xml)
        case "xml", "plist", "entitlements", "svg", "storyboard", "xib": return .xml
        case "yml", "yaml": return .yaml
        case "lua": return .lua
        case "rs": return .rust
        case "kt", "kts": return .kotlin
        case "wat", "wast": return .wat
        case "sh", "bash", "zsh": return .shell
        case "md", "markdown": return .markdown
        default:
            break
        }

        if name == "package.swift" { return .swift }
        if name == "podfile" || name == "fastfile" { return .plainText }
        if name == "project.pbxproj" { return .json }

        if let firstLine = content?.components(separatedBy: .newlines).first {
            if firstLine.contains("python") { return .python }
            if firstLine.contains("node") { return .javascript }
            if firstLine.hasPrefix("#!/bin/sh") || firstLine.hasPrefix("#!/bin/bash") || firstLine.hasPrefix("#!/usr/bin/env bash") {
                return .shell
            }
            if firstLine.trimmingCharacters(in: .whitespaces).hasPrefix("<?xml") {
                return .xml
            }
        }
        return .plainText
    }
}

public struct LanguageDefinition: Sendable {
    public let language: SourceLanguage
    public let keywords: Set<String>
    public let builtinTypes: Set<String>
    public let snippets: [(label: String, detail: String, insertion: String)]

    public static func definition(for language: SourceLanguage) -> LanguageDefinition {
        switch language {
        case .swift:
            return LanguageDefinition(
                language: .swift,
                keywords: [
                    "import", "struct", "class", "enum", "protocol", "actor", "extension", "func", "var", "let",
                    "if", "else", "guard", "switch", "case", "default", "for", "in", "while", "repeat", "break",
                    "continue", "return", "throw", "throws", "rethrows", "try", "catch", "do", "async", "await",
                    "public", "private", "fileprivate", "internal", "open", "final", "static", "override",
                    "mutating", "nonmutating", "init", "deinit", "self", "Self", "super", "true", "false", "nil",
                    "some", "any", "where", "as", "is", "typealias", "associatedtype", "inout", "defer", "weak", "unowned"
                ],
                builtinTypes: [
                    "Int", "UInt", "Double", "Float", "Bool", "String", "Character", "Array", "Dictionary", "Set",
                    "Optional", "Result", "Error", "Data", "URL", "Date", "UUID", "View", "Scene", "WindowGroup",
                    "NavigationStack", "VStack", "HStack", "ZStack", "Text", "Button", "Image", "List", "ScrollView",
                    "State", "Binding", "ObservedObject", "StateObject", "Environment", "ObservableObject",
                    "UIViewController", "UIView", "UILabel", "UIButton", "UIColor", "CGFloat", "CGRect", "MainActor"
                ],
                snippets: [
                    ("struct View", "SwiftUI View template", "struct MyView: View {\n    var body: some View {\n        Text(\"Hello\")\n    }\n}"),
                    ("func", "Function declaration", "func name() {\n    \n}"),
                    ("guard let", "Optional unwrap", "guard let value = optional else { return }")
                ]
            )
        case .objectiveC:
            return LanguageDefinition(
                language: .objectiveC,
                keywords: [
                    "@interface", "@implementation", "@end", "@property", "@synthesize", "@dynamic", "@protocol",
                    "@selector", "@encode", "@try", "@catch", "@finally", "@throw", "@autoreleasepool", "@class",
                    "#import", "#include", "#define", "if", "else", "for", "while", "do", "switch", "case", "default",
                    "break", "continue", "return", "typedef", "struct", "enum", "static", "const", "void", "YES", "NO", "nil", "self", "super"
                ],
                builtinTypes: [
                    "NSObject", "NSString", "NSArray", "NSDictionary", "NSNumber", "NSData", "NSURL", "NSError",
                    "NSInteger", "NSUInteger", "BOOL", "CGFloat", "UIViewController", "UIView", "id", "instancetype"
                ],
                snippets: [
                    ("@interface", "Obj-C interface", "@interface MyClass : NSObject\n@end"),
                    ("NSLog", "Log output", "NSLog(@\"%@\", object);")
                ]
            )
        case .c:
            return LanguageDefinition(
                language: .c,
                keywords: [
                    "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else", "enum",
                    "extern", "float", "for", "goto", "if", "inline", "int", "long", "register", "restrict", "return",
                    "short", "signed", "sizeof", "static", "struct", "switch", "typedef", "union", "unsigned", "void",
                    "volatile", "while", "true", "false", "NULL"
                ],
                builtinTypes: [
                    "size_t", "ssize_t", "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t", "bool", "FILE"
                ],
                snippets: [
                    ("main", "C main entry", "int main() {\n    printf(\"Hello\\n\");\n    return 0;\n}"),
                    ("for", "For loop", "for (int i = 0; i < n; i = i + 1) {\n    \n}")
                ]
            )
        case .cpp:
            return LanguageDefinition(
                language: .cpp,
                keywords: [
                    "alignas", "alignof", "auto", "bool", "break", "case", "catch", "char", "class", "const", "constexpr",
                    "continue", "default", "delete", "do", "double", "else", "enum", "explicit", "export", "extern",
                    "false", "float", "for", "friend", "if", "inline", "int", "long", "mutable", "namespace", "new",
                    "noexcept", "nullptr", "operator", "private", "protected", "public", "return", "short", "signed",
                    "sizeof", "static", "struct", "switch", "template", "this", "throw", "true", "try", "typedef",
                    "typename", "union", "unsigned", "using", "virtual", "void", "volatile", "while"
                ],
                builtinTypes: [
                    "std", "string", "vector", "map", "unordered_map", "set", "pair", "unique_ptr", "shared_ptr",
                    "cout", "cin", "cerr", "endl", "size_t", "int32_t", "int64_t"
                ],
                snippets: [
                    ("class", "C++ class", "class MyClass {\npublic:\n    MyClass() {}\n};"),
                    ("std::cout", "Stream output", "std::cout << \"\" << std::endl;")
                ]
            )
        case .javascript:
            return LanguageDefinition(
                language: .javascript,
                keywords: [
                    "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger", "default",
                    "delete", "do", "else", "export", "extends", "false", "finally", "for", "function", "if", "import",
                    "in", "instanceof", "let", "new", "null", "of", "return", "static", "super", "switch", "this",
                    "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "with", "yield"
                ],
                builtinTypes: [
                    "console", "Array", "Object", "String", "Number", "Boolean", "Map", "Set", "Promise", "JSON", "Math", "Date", "Error", "RegExp"
                ],
                snippets: [
                    ("function", "JS function", "function name(arg) {\n  return arg;\n}"),
                    ("console.log", "Console log", "console.log();")
                ]
            )
        case .typescript:
            return LanguageDefinition(
                language: .typescript,
                keywords: [
                    "abstract", "any", "as", "async", "await", "boolean", "break", "case", "catch", "class", "const",
                    "continue", "declare", "default", "delete", "do", "else", "enum", "export", "extends", "false",
                    "finally", "for", "from", "function", "if", "implements", "import", "in", "infer", "instanceof",
                    "interface", "is", "keyof", "let", "module", "namespace", "never", "new", "null", "number", "object",
                    "of", "override", "private", "protected", "public", "readonly", "return", "static", "string", "super",
                    "switch", "this", "throw", "true", "try", "type", "typeof", "undefined", "unknown", "var", "void", "while"
                ],
                builtinTypes: [
                    "Array", "Promise", "Record", "Partial", "Required", "Readonly", "Pick", "Omit", "Map", "Set", "console", "JSON", "Math"
                ],
                snippets: [
                    ("interface", "TS interface", "interface Item {\n  id: string;\n}"),
                    ("function", "Typed function", "function run(input: string): void {\n  console.log(input);\n}")
                ]
            )
        case .python:
            return LanguageDefinition(
                language: .python,
                keywords: [
                    "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class", "continue",
                    "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if", "import", "in",
                    "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with", "yield"
                ],
                builtinTypes: [
                    "int", "float", "str", "bool", "list", "dict", "set", "tuple", "print", "len", "range", "enumerate",
                    "zip", "map", "filter", "sorted", "sum", "min", "max", "abs", "round", "isinstance", "type", "self"
                ],
                snippets: [
                    ("def", "Python function", "def name(arg):\n    return arg"),
                    ("class", "Python class", "class MyClass:\n    def __init__(self):\n        pass")
                ]
            )
        case .html:
            return LanguageDefinition(
                language: .html,
                keywords: ["<!DOCTYPE", "html", "head", "body", "div", "span", "p", "a", "script", "style", "link", "meta", "section", "main", "header", "footer", "button", "input"],
                builtinTypes: ["class", "id", "href", "src", "type", "rel", "content", "charset", "name", "value"],
                snippets: [("html5", "HTML5 boilerplate", "<!DOCTYPE html>\n<html>\n<head><meta charset=\"utf-8\"><title>App</title></head>\n<body>\n  <h1>Hello</h1>\n</body>\n</html>")]
            )
        case .css:
            return LanguageDefinition(
                language: .css,
                keywords: ["@media", "@import", "@keyframes", "@supports", "from", "to", "important"],
                builtinTypes: ["display", "flex", "grid", "color", "background", "margin", "padding", "border", "font-size", "position", "width", "height"],
                snippets: []
            )
        case .json:
            return LanguageDefinition(
                language: .json,
                keywords: ["true", "false", "null"],
                builtinTypes: [],
                snippets: []
            )
        case .xml:
            return LanguageDefinition(
                language: .xml,
                keywords: ["plist", "dict", "key", "string", "array", "integer", "true", "false"],
                builtinTypes: ["version", "encoding", "xmlns"],
                snippets: []
            )
        case .yaml:
            return LanguageDefinition(
                language: .yaml,
                keywords: ["true", "false", "null", "yes", "no", "on", "off"],
                builtinTypes: ["name", "version", "targets", "dependencies", "settings", "runs-on", "steps"],
                snippets: []
            )
        case .lua:
            return LanguageDefinition(
                language: .lua,
                keywords: [
                    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
                    "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"
                ],
                builtinTypes: ["print", "pairs", "ipairs", "table", "string", "math", "tonumber", "tostring", "require"],
                snippets: [("function", "Lua function", "local function name(arg)\n  return arg\nend")]
            )
        case .rust:
            return LanguageDefinition(
                language: .rust,
                keywords: [
                    "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else", "enum", "extern",
                    "false", "fn", "for", "if", "impl", "in", "let", "loop", "match", "mod", "move", "mut", "pub",
                    "ref", "return", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe",
                    "use", "where", "while"
                ],
                builtinTypes: [
                    "i8", "i16", "i32", "i64", "isize", "u8", "u16", "u32", "u64", "usize", "f32", "f64", "bool",
                    "char", "str", "String", "Vec", "Option", "Result", "Box", "Some", "None", "Ok", "Err", "println"
                ],
                snippets: [("fn", "Rust function", "fn main() {\n    println!(\"Hello\");\n}")]
            )
        case .kotlin:
            return LanguageDefinition(
                language: .kotlin,
                keywords: [
                    "as", "break", "class", "companion", "const", "continue", "data", "do", "else", "enum", "false",
                    "for", "fun", "if", "in", "init", "interface", "is", "lateinit", "null", "object", "open", "override",
                    "package", "private", "protected", "public", "return", "sealed", "super", "suspend", "this",
                    "throw", "true", "try", "typealias", "val", "var", "when", "while", "import"
                ],
                builtinTypes: [
                    "Int", "Long", "Double", "Float", "Boolean", "String", "Unit", "Any", "Nothing", "List", "MutableList",
                    "Map", "Set", "println"
                ],
                snippets: [("fun", "Kotlin function", "fun main() {\n    println(\"Hello\")\n}")]
            )
        case .wat:
            return LanguageDefinition(
                language: .wat,
                keywords: [
                    "module", "func", "param", "result", "local", "global", "memory", "table", "elem", "data",
                    "import", "export", "type", "start", "if", "then", "else", "loop", "block", "br", "br_if",
                    "call", "return", "drop", "select", "local.get", "local.set", "i32.const", "i32.add",
                    "i32.sub", "i32.mul", "i32.store", "i32.load"
                ],
                builtinTypes: ["i32", "i64", "f32", "f64", "funcref", "externref"],
                snippets: []
            )
        case .shell:
            return LanguageDefinition(
                language: .shell,
                keywords: ["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "case", "esac", "function", "export", "local", "return", "exit"],
                builtinTypes: ["echo", "cd", "ls", "mkdir", "cp", "mv", "rm", "grep", "find", "cat"],
                snippets: []
            )
        case .markdown, .plainText:
            return LanguageDefinition(language: language, keywords: [], builtinTypes: [], snippets: [])
        }
    }

    public static func quickHelpSummary(for symbol: String, language: SourceLanguage) -> String {
        switch symbol {
        case "View": return "SwiftUI: A type that represents part of your app's user interface and provides modifiers to configure views."
        case "State": return "SwiftUI: A property wrapper type that can read and write a value managed by SwiftUI."
        case "UIViewController": return "UIKit: An object that manages a view hierarchy for your UIKit app."
        case "printf": return "C Stdlib (<stdio.h>): Formats and prints characters to stdout. Supported in ZXCode C99 -> WASI compiler."
        case "fd_write": return "WASI Preview 1: Writes vectors of bytes to an open file descriptor (1 = stdout, 2 = stderr)."
        case "console": return "JavaScriptCore: Captures console.log/warn/error output inside ZXCode Debug Console."
        default:
            return "\(language.rawValue) symbol '\(symbol)'. Use Symbol Navigator or Go to Definition to inspect declarations in this workspace."
        }
    }
}
