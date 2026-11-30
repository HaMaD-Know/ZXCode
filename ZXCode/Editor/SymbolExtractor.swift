import Foundation

public enum SymbolExtractor {
    public static func extractSymbols(from source: String, language: SourceLanguage, fileURL: URL? = nil) -> [CodeSymbol] {
        let lines = source.components(separatedBy: .newlines)
        var symbols: [CodeSymbol] = []

        for (idx, rawLine) in lines.enumerated() {
            let lineNum = idx + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            switch language {
            case .swift:
                if let name = captureFirst(pattern: #"\bstruct\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*View\b"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .view, line: lineNum, detail: "View", fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bstruct\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .struct, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .class, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\benum\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .enum, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bprotocol\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .protocol, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bactor\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .actor, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bextension\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .extension, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bfunc\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .python:
                if let name = captureFirst(pattern: #"^class\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .class, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"^(?:async\s+)?def\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .c, .cpp, .objectiveC:
                if let name = captureFirst(pattern: #"^#define\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .macro, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"^(?:class|struct)\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .struct, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"^@interface\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .class, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"^[A-Za-z_][A-Za-z0-9_:*&\s]+\s+([A-Za-z_][A-Za-z0-9_]*)\s*\([^;]*\)\s*\{"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .javascript, .typescript:
                if let name = captureFirst(pattern: #"\binterface\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .protocol, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .class, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bfunction\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .rust:
                if let name = captureFirst(pattern: #"\bstruct\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .struct, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\benum\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .enum, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\btrait\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .protocol, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bfn\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .kotlin:
                if let name = captureFirst(pattern: #"\bclass\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .class, line: lineNum, fileURL: fileURL))
                } else if let name = captureFirst(pattern: #"\bfun\s+([A-Za-z_][A-Za-z0-9_]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .lua:
                if let name = captureFirst(pattern: #"^(?:local\s+)?function\s+([A-Za-z_][A-Za-z0-9_.:]*)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: "\(name)()", kind: .function, line: lineNum, fileURL: fileURL))
                }
            case .wat:
                if let name = captureFirst(pattern: #"\(func\s+(\$[A-Za-z0-9_.-]+)"#, in: trimmed) {
                    symbols.append(CodeSymbol(name: name, kind: .function, line: lineNum, fileURL: fileURL))
                }
            default:
                break
            }
        }
        return symbols
    }

    public static func detectFoldRegions(in source: String, language: SourceLanguage) -> [FoldRegion] {
        let lines = source.components(separatedBy: .newlines)
        guard lines.count > 1 else { return [] }

        if language.usesIndentationFolding {
            return detectIndentationFolds(lines: lines)
        }

        var regions: [FoldRegion] = []
        var stack: [Int] = []

        for (idx, line) in lines.enumerated() {
            let lineNum = idx + 1
            var inString = false
            var prev: Character = "\0"
            for ch in line {
                if (ch == "\"" || ch == "'") && prev != "\\" {
                    inString.toggle()
                }
                if !inString {
                    if ch == "{" {
                        stack.append(lineNum)
                    } else if ch == "}", let start = stack.popLast() {
                        if lineNum > start {
                            regions.append(FoldRegion(startLine: start, endLine: lineNum))
                        }
                    }
                }
                prev = ch
            }
        }

        return regions.sorted { $0.startLine < $1.startLine }
    }

    private static func detectIndentationFolds(lines: [String]) -> [FoldRegion] {
        var regions: [FoldRegion] = []
        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":") && !trimmed.hasPrefix("#") {
                let baseIndent = lines[i].prefix { $0 == " " || $0 == "\t" }.count
                var endIdx = i
                var j = i + 1
                while j < lines.count {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty {
                        let indent = lines[j].prefix { $0 == " " || $0 == "\t" }.count
                        if indent <= baseIndent {
                            break
                        }
                        endIdx = j
                    }
                    j += 1
                }
                if endIdx > i {
                    regions.append(FoldRegion(startLine: i + 1, endLine: endIdx + 1, label: "..."))
                }
            }
            i += 1
        }
        return regions
    }

    private static func captureFirst(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[range])
    }
}
