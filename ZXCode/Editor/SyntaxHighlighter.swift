import UIKit

public enum HighlightTokenKind: Equatable, Sendable {
    case plain
    case keyword
    case type
    case string
    case number
    case comment
    case attribute
    case function
    case preprocessor
    case tag
}

public struct HighlightToken: Equatable, Sendable {
    public let range: NSRange
    public let kind: HighlightTokenKind
}

public enum SyntaxHighlighter {
    public static func tokenize(_ source: String, language: SourceLanguage) -> [HighlightToken] {
        guard language != .plainText, !source.isEmpty else { return [] }
        let ns = source as NSString
        let length = ns.length
        let def = LanguageDefinition.definition(for: language)

        var tokens: [HighlightToken] = []
        tokens.reserveCapacity(min(length / 8, 8192))

        var i = 0
        let lineComment = language.lineCommentPrefix
        let blockDelims = language.blockCommentDelimiters

        func charAt(_ idx: Int) -> unichar {
            ns.character(at: idx)
        }

        func matches(_ str: String, at idx: Int) -> Bool {
            let utf16Count = str.utf16.count
            guard idx + utf16Count <= length else { return false }
            return ns.substring(with: NSRange(location: idx, length: utf16Count)) == str
        }

        func isWordStart(_ c: unichar) -> Bool {
            (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95
        }

        func isWordChar(_ c: unichar) -> Bool {
            isWordStart(c) || (c >= 48 && c <= 57) || (language == .wat && (c == 46 || c == 36))
        }

        while i < length {
            let c = charAt(i)

            // Whitespace
            if c == 32 || c == 9 || c == 10 || c == 13 {
                i += 1
                continue
            }

            // Line comment
            if let lineComment, matches(lineComment, at: i) {
                let start = i
                i += lineComment.utf16.count
                while i < length && charAt(i) != 10 && charAt(i) != 13 {
                    i += 1
                }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .comment))
                continue
            }

            // Block comment
            if let (openDelim, closeDelim) = blockDelims, matches(openDelim, at: i) {
                let start = i
                i += openDelim.utf16.count
                while i < length && !matches(closeDelim, at: i) {
                    i += 1
                }
                if i < length {
                    i += closeDelim.utf16.count
                }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .comment))
                continue
            }

            // Triple-quoted strings (Swift / Python)
            if (language == .swift || language == .python) && (matches("\"\"\"", at: i) || (language == .python && matches("'''", at: i))) {
                let delim = charAt(i) == 34 ? "\"\"\"" : "'''"
                let start = i
                i += 3
                while i < length && !matches(delim, at: i) {
                    if charAt(i) == 92 && i + 1 < length { i += 2 } else { i += 1 }
                }
                if i < length { i += 3 }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .string))
                continue
            }

            // Single/Double quoted strings & backticks
            if c == 34 || c == 39 || (c == 96 && (language == .javascript || language == .typescript)) {
                let quote = c
                let start = i
                i += 1
                while i < length {
                    let ch = charAt(i)
                    if ch == 92 && i + 1 < length {
                        i += 2
                        continue
                    }
                    if ch == quote {
                        i += 1
                        break
                    }
                    if ch == 10 && quote != 96 {
                        break
                    }
                    i += 1
                }
                let kind: HighlightTokenKind
                if language == .json && i < length {
                    var look = i
                    while look < length && (charAt(look) == 32 || charAt(look) == 9) { look += 1 }
                    kind = (look < length && charAt(look) == 58) ? .tag : .string
                } else {
                    kind = .string
                }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: kind))
                continue
            }

            // Preprocessor directives (#include, #define, #if...)
            if c == 35 && (language == .c || language == .cpp || language == .objectiveC || language == .swift) {
                let start = i
                i += 1
                while i < length && isWordChar(charAt(i)) { i += 1 }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .preprocessor))
                continue
            }

            // Attributes / Obj-C directives (@State, @main, @interface)
            if c == 64 {
                let start = i
                i += 1
                while i < length && isWordChar(charAt(i)) { i += 1 }
                let word = ns.substring(with: NSRange(location: start, length: i - start))
                let kind: HighlightTokenKind = def.keywords.contains(word) ? .keyword : .attribute
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: kind))
                continue
            }

            // XML/HTML tags
            if language.isMarkup && c == 60 {
                let start = i
                i += 1
                if i < length && (charAt(i) == 47 || charAt(i) == 63 || charAt(i) == 33) { i += 1 }
                while i < length && (isWordChar(charAt(i)) || charAt(i) == 45 || charAt(i) == 58) { i += 1 }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .tag))
                continue
            }

            // Numbers
            if (c >= 48 && c <= 57) {
                let start = i
                i += 1
                while i < length {
                    let ch = charAt(i)
                    if (ch >= 48 && ch <= 57) || (ch >= 65 && ch <= 70) || (ch >= 97 && ch <= 102)
                        || ch == 120 || ch == 88 || ch == 98 || ch == 66 || ch == 111 || ch == 46 || ch == 95 {
                        i += 1
                    } else {
                        break
                    }
                }
                tokens.append(HighlightToken(range: NSRange(location: start, length: i - start), kind: .number))
                continue
            }

            // Identifiers, Keywords, Types, Functions, YAML keys
            if isWordStart(c) || (language == .wat && c == 36) {
                let start = i
                i += 1
                while i < length && isWordChar(charAt(i)) { i += 1 }
                let range = NSRange(location: start, length: i - start)
                let word = ns.substring(with: range)

                if def.keywords.contains(word) {
                    tokens.append(HighlightToken(range: range, kind: .keyword))
                } else if def.builtinTypes.contains(word) {
                    tokens.append(HighlightToken(range: range, kind: .type))
                } else if language == .yaml && i < length && charAt(i) == 58 {
                    tokens.append(HighlightToken(range: range, kind: .tag))
                } else if i < length && charAt(i) == 40 {
                    tokens.append(HighlightToken(range: range, kind: .function))
                } else if let first = word.first, first.isUppercase, word.count > 1, !language.isMarkup {
                    tokens.append(HighlightToken(range: range, kind: .type))
                }
                continue
            }

            i += 1
        }

        return tokens
    }

    public static func attributedString(
        for source: String,
        language: SourceLanguage,
        palette: IDEThemePalette,
        font: UIFont,
        diagnostics: [Diagnostic] = []
    ) -> NSAttributedString {
        let attributed = NSMutableAttributedString(
            string: source,
            attributes: [
                .font: font,
                .foregroundColor: palette.uiPlainText
            ]
        )
        applyHighlighting(to: attributed, source: source, range: NSRange(location: 0, length: (source as NSString).length), language: language, palette: palette, diagnostics: diagnostics)
        return attributed
    }

    public static func applyHighlighting(
        to storage: NSMutableAttributedString,
        source: String,
        range: NSRange,
        language: SourceLanguage,
        palette: IDEThemePalette,
        diagnostics: [Diagnostic] = []
    ) {
        let ns = source as NSString
        guard range.location + range.length <= ns.length else { return }

        storage.addAttribute(.foregroundColor, value: palette.uiPlainText, range: range)
        storage.removeAttribute(.underlineStyle, range: range)
        storage.removeAttribute(.underlineColor, range: range)

        let slice = ns.substring(with: range)
        let tokens = tokenize(slice, language: language)
        for token in tokens {
            let globalRange = NSRange(location: range.location + token.range.location, length: token.range.length)
            guard globalRange.location + globalRange.length <= storage.length else { continue }
            let color: UIColor
            switch token.kind {
            case .plain: color = palette.uiPlainText
            case .keyword: color = palette.uiKeyword
            case .type: color = palette.uiType
            case .string: color = palette.uiString
            case .number: color = palette.uiNumber
            case .comment: color = palette.uiComment
            case .attribute: color = palette.uiAttribute
            case .function: color = palette.uiFunction
            case .preprocessor: color = palette.uiPreprocessor
            case .tag: color = palette.uiTag
            }
            storage.addAttribute(.foregroundColor, value: color, range: globalRange)
        }

        if !diagnostics.isEmpty {
            let lines = ns.components(separatedBy: "\n")
            var lineOffsets: [Int] = []
            lineOffsets.reserveCapacity(lines.count)
            var cursor = 0
            for l in lines {
                lineOffsets.append(cursor)
                cursor += (l as NSString).length + 1
            }

            for diag in diagnostics {
                let lineIdx = diag.line - 1
                guard lineIdx >= 0 && lineIdx < lines.count else { continue }
                let lineStart = lineOffsets[lineIdx]
                let lineLen = (lines[lineIdx] as NSString).length
                guard lineLen > 0 else { continue }
                let diagRange = NSRange(location: lineStart, length: lineLen)
                guard diagRange.location >= range.location && diagRange.location + diagRange.length <= range.location + range.length else { continue }
                let color: UIColor = diag.severity == .error ? .systemRed : (diag.severity == .warning ? .systemYellow : .systemBlue)
                storage.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: diagRange)
                storage.addAttribute(.underlineColor, value: color, range: diagRange)
            }
        }
    }
}
