import Foundation

public struct CompletionItem: Identifiable, Hashable, Sendable {
    public let id = UUID()
    public let label: String
    public let detail: String
    public let insertionText: String
    public let iconName: String

    public init(label: String, detail: String, insertionText: String, iconName: String) {
        self.label = label
        self.detail = detail
        self.insertionText = insertionText
        self.iconName = iconName
    }
}

public enum CodeCompletionEngine {
    public static func completions(
        prefix: String,
        language: SourceLanguage,
        source: String,
        workspaceSymbols: [CodeSymbol] = []
    ) -> [CompletionItem] {
        let query = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }

        let def = LanguageDefinition.definition(for: language)
        var candidates: [CompletionItem] = []
        var seen: Set<String> = []

        func add(_ item: CompletionItem) {
            if seen.insert(item.label).inserted {
                candidates.append(item)
            }
        }

        for snippet in def.snippets where snippet.label.localizedCaseInsensitiveContains(query) {
            add(CompletionItem(label: snippet.label, detail: snippet.detail, insertionText: snippet.insertion, iconName: "wand.and.stars"))
        }

        for sym in workspaceSymbols where sym.name.localizedCaseInsensitiveContains(query) {
            add(CompletionItem(label: sym.name, detail: sym.kind.rawValue, insertionText: sym.name, iconName: sym.kind.iconName))
        }

        for kw in def.keywords where kw.lowercased().hasPrefix(query.lowercased()) {
            add(CompletionItem(label: kw, detail: "Keyword", insertionText: kw, iconName: "k.square"))
        }

        for typeName in def.builtinTypes where typeName.lowercased().hasPrefix(query.lowercased()) {
            add(CompletionItem(label: typeName, detail: "Type / API", insertionText: typeName, iconName: "t.square"))
        }

        // Local identifiers from current file (bounded scan for M2 responsiveness)
        let localWords = extractLocalIdentifiers(from: String(source.prefix(40_000)))
        for word in localWords where word != query && word.lowercased().hasPrefix(query.lowercased()) {
            add(CompletionItem(label: word, detail: "Local", insertionText: word, iconName: "textformat.abc"))
        }

        return candidates.sorted { lhs, rhs in
            let lPrefix = lhs.label.lowercased().hasPrefix(query.lowercased())
            let rPrefix = rhs.label.lowercased().hasPrefix(query.lowercased())
            if lPrefix != rPrefix { return lPrefix }
            return lhs.label < rhs.label
        }
        .prefix(20)
        .map { $0 }
    }

    private static func extractLocalIdentifiers(from text: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        var current = ""
        for ch in text {
            if ch.isLetter || ch.isNumber || ch == "_" {
                current.append(ch)
            } else if !current.isEmpty {
                if current.count >= 2 && !(current.first?.isNumber ?? true) && seen.insert(current).inserted {
                    result.append(current)
                }
                current = ""
            }
        }
        return result
    }
}
