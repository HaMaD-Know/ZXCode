import SwiftUI
import UIKit

// MARK: - SwiftUI Wrapper for Editor + Find/Replace + Autocomplete + Multi-line Helpers

public struct CodeEditorContainerView: View {
    @Binding public var text: String
    public let fileURL: URL
    public let language: SourceLanguage
    public let palette: IDEThemePalette
    public let font: UIFont
    public let tabWidth: Int
    public let wordWrap: Bool
    public let autoClosePairs: Bool
    public let diagnostics: [Diagnostic]
    public let breakpoints: Set<Int>
    public let foldRegions: [FoldRegion]
    public let workspaceSymbols: [CodeSymbol]
    @Binding public var isFindVisible: Bool
    @Binding public var goToLine: Int?
    public let onToggleBreakpoint: (Int) -> Void
    public let onCursorChange: (Int, Int) -> Void

    @State private var findQuery = ""
    @State private var replaceQuery = ""
    @State private var caseSensitive = false
    @State private var useRegex = false
    @State private var matchRanges: [NSRange] = []
    @State private var currentMatchIndex = 0
    @State private var selectedRange = NSRange(location: 0, length: 0)
    @State private var collapsedFoldStarts: Set<Int> = []
    @State private var completionItems: [CompletionItem] = []
    @State private var completionPrefix: String = ""
    @State private var triggerAction: EditorCommandAction?

    public init(
        text: Binding<String>,
        fileURL: URL,
        language: SourceLanguage,
        palette: IDEThemePalette,
        font: UIFont,
        tabWidth: Int,
        wordWrap: Bool,
        autoClosePairs: Bool,
        diagnostics: [Diagnostic],
        breakpoints: Set<Int>,
        foldRegions: [FoldRegion],
        workspaceSymbols: [CodeSymbol],
        isFindVisible: Binding<Bool>,
        goToLine: Binding<Int?>,
        onToggleBreakpoint: @escaping (Int) -> Void,
        onCursorChange: @escaping (Int, Int) -> Void
    ) {
        self._text = text
        self.fileURL = fileURL
        self.language = language
        self.palette = palette
        self.font = font
        self.tabWidth = tabWidth
        self.wordWrap = wordWrap
        self.autoClosePairs = autoClosePairs
        self.diagnostics = diagnostics
        self.breakpoints = breakpoints
        self.foldRegions = foldRegions
        self.workspaceSymbols = workspaceSymbols
        self._isFindVisible = isFindVisible
        self._goToLine = goToLine
        self.onToggleBreakpoint = onToggleBreakpoint
        self.onCursorChange = onCursorChange
    }

    public var body: some View {
        VStack(spacing: 0) {
            if isFindVisible {
                findReplaceBar
            }

            ZStack(alignment: .bottomLeading) {
                UIKitCodeEditorView(
                    text: $text,
                    selectedRange: $selectedRange,
                    goToLine: $goToLine,
                    triggerAction: $triggerAction,
                    language: language,
                    palette: palette,
                    font: font,
                    tabWidth: tabWidth,
                    wordWrap: wordWrap,
                    autoClosePairs: autoClosePairs,
                    diagnostics: diagnostics,
                    breakpoints: breakpoints,
                    foldRegions: foldRegions,
                    collapsedFoldStarts: collapsedFoldStarts,
                    highlightMatches: matchRanges,
                    activeMatchIndex: currentMatchIndex,
                    onToggleBreakpoint: onToggleBreakpoint,
                    onToggleFold: { startLine in
                        if collapsedFoldStarts.contains(startLine) {
                            collapsedFoldStarts.remove(startLine)
                        } else {
                            collapsedFoldStarts.insert(startLine)
                        }
                    },
                    onCursorChange: { line, col, wordPrefix in
                        onCursorChange(line, col)
                        completionPrefix = wordPrefix
                        if wordPrefix.count >= 2 {
                            completionItems = CodeCompletionEngine.completions(
                                prefix: wordPrefix,
                                language: language,
                                source: text,
                                workspaceSymbols: workspaceSymbols
                            )
                        } else {
                            completionItems = []
                        }
                    }
                )

                if !completionItems.isEmpty {
                    completionPopup
                        .padding(.leading, 72)
                        .padding(.bottom, 12)
                }
            }
        }
        .onChange(of: findQuery) { _, _ in recomputeMatches() }
        .onChange(of: caseSensitive) { _, _ in recomputeMatches() }
        .onChange(of: useRegex) { _, _ in recomputeMatches() }
    }

    private var findReplaceBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(palette.secondaryText)
            TextField("Find...", text: $findQuery)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 200)
            TextField("Replace...", text: $replaceQuery)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 170)

            Toggle("Aa", isOn: $caseSensitive)
                .toggleStyle(.button)
                .controlSize(.small)
            Toggle(".*", isOn: $useRegex)
                .toggleStyle(.button)
                .controlSize(.small)

            Text(matchRanges.isEmpty ? "0" : "\(currentMatchIndex + 1)/\(matchRanges.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(palette.secondaryText)
                .frame(minWidth: 44)

            Button {
                navigateMatch(delta: -1)
            } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(matchRanges.isEmpty)

            Button {
                navigateMatch(delta: 1)
            } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(matchRanges.isEmpty)

            Button("Replace") { replaceCurrent() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(matchRanges.isEmpty)

            Button("All") { replaceAll() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(matchRanges.isEmpty)

            Spacer()

            Button("Comment") { triggerAction = .toggleComment }
                .buttonStyle(.bordered)
                .controlSize(.small)
            Button("Dup Line") { triggerAction = .duplicateLine }
                .buttonStyle(.bordered)
                .controlSize(.small)

            Button {
                isFindVisible = false
                matchRanges = []
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.toolbarBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.border), alignment: .bottom)
    }

    private var completionPopup: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(completionItems.prefix(8)) { item in
                Button {
                    applyCompletion(item)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.iconName)
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                            .frame(width: 16)
                        Text(item.label)
                            .font(.system(.caption, design: .monospaced).weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Spacer()
                        Text(item.detail)
                            .font(.caption2)
                            .foregroundStyle(palette.secondaryText)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 300)
        .background(palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
    }

    private func applyCompletion(_ item: CompletionItem) {
        let ns = text as NSString
        let prefixLen = (completionPrefix as NSString).length
        let replaceLoc = max(0, selectedRange.location - prefixLen)
        guard replaceLoc + prefixLen <= ns.length else { return }
        let updated = ns.replacingCharacters(in: NSRange(location: replaceLoc, length: prefixLen), with: item.insertionText)
        text = updated
        let newCursor = replaceLoc + (item.insertionText as NSString).length
        selectedRange = NSRange(location: newCursor, length: 0)
        completionItems = []
    }

    private func recomputeMatches() {
        guard !findQuery.isEmpty else {
            matchRanges = []
            currentMatchIndex = 0
            return
        }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var results: [NSRange] = []
        if useRegex {
            var opts: NSRegularExpression.Options = []
            if !caseSensitive { opts.insert(.caseInsensitive) }
            if let regex = try? NSRegularExpression(pattern: findQuery, options: opts) {
                results = regex.matches(in: text, range: full).map { $0.range }
            }
        } else {
            let opts: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
            var searchLoc = 0
            while searchLoc < ns.length {
                let r = ns.range(of: findQuery, options: opts, range: NSRange(location: searchLoc, length: ns.length - searchLoc))
                if r.location == NSNotFound { break }
                results.append(r)
                searchLoc = r.location + max(1, r.length)
            }
        }
        matchRanges = results
        currentMatchIndex = 0
        if let first = results.first {
            selectedRange = first
        }
    }

    private func navigateMatch(delta: Int) {
        guard !matchRanges.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex + delta + matchRanges.count) % matchRanges.count
        selectedRange = matchRanges[currentMatchIndex]
    }

    private func replaceCurrent() {
        guard !matchRanges.isEmpty, currentMatchIndex < matchRanges.count else { return }
        let r = matchRanges[currentMatchIndex]
        let ns = text as NSString
        guard r.location + r.length <= ns.length else { return }
        text = ns.replacingCharacters(in: r, with: replaceQuery)
        recomputeMatches()
    }

    private func replaceAll() {
        guard !matchRanges.isEmpty else { return }
        let ns = NSMutableString(string: text)
        for r in matchRanges.reversed() {
            if r.location + r.length <= ns.length {
                ns.replaceCharacters(in: r, with: replaceQuery)
            }
        }
        text = ns as String
        recomputeMatches()
    }
}

public enum EditorCommandAction: Equatable {
    case toggleComment
    case duplicateLine
}

// MARK: - UIKit TextView + Custom Gutter

public struct UIKitCodeEditorView: UIViewRepresentable {
    @Binding public var text: String
    @Binding public var selectedRange: NSRange
    @Binding public var goToLine: Int?
    @Binding public var triggerAction: EditorCommandAction?

    public let language: SourceLanguage
    public let palette: IDEThemePalette
    public let font: UIFont
    public let tabWidth: Int
    public let wordWrap: Bool
    public let autoClosePairs: Bool
    public let diagnostics: [Diagnostic]
    public let breakpoints: Set<Int>
    public let foldRegions: [FoldRegion]
    public let collapsedFoldStarts: Set<Int>
    public let highlightMatches: [NSRange]
    public let activeMatchIndex: Int
    public let onToggleBreakpoint: (Int) -> Void
    public let onToggleFold: (Int) -> Void
    public let onCursorChange: (Int, Int, String) -> Void

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeUIView(context: Context) -> ZXEditorContainerUIView {
        let view = ZXEditorContainerUIView()
        view.textView.delegate = context.coordinator
        view.gutterView.onTapLine = { line in
            context.coordinator.parent.onToggleBreakpoint(line)
        }
        view.gutterView.onTapFold = { startLine in
            context.coordinator.parent.onToggleFold(startLine)
        }
        view.configure(
            text: text,
            language: language,
            palette: palette,
            font: font,
            wordWrap: wordWrap,
            diagnostics: diagnostics,
            breakpoints: breakpoints,
            foldRegions: foldRegions,
            collapsedFoldStarts: collapsedFoldStarts,
            matches: highlightMatches,
            activeMatchIndex: activeMatchIndex
        )
        return view
    }

    public func updateUIView(_ uiView: ZXEditorContainerUIView, context: Context) {
        context.coordinator.parent = self
        if let action = triggerAction {
            DispatchQueue.main.async {
                context.coordinator.performAction(action, in: uiView.textView)
                self.triggerAction = nil
            }
        }
        if let line = goToLine {
            DispatchQueue.main.async {
                uiView.scrollToLine(line)
                self.goToLine = nil
            }
        }

        let needsTextSync = uiView.textView.text != text && !context.coordinator.isEditingInternal
        uiView.configure(
            text: needsTextSync ? text : nil,
            language: language,
            palette: palette,
            font: font,
            wordWrap: wordWrap,
            diagnostics: diagnostics,
            breakpoints: breakpoints,
            foldRegions: foldRegions,
            collapsedFoldStarts: collapsedFoldStarts,
            matches: highlightMatches,
            activeMatchIndex: activeMatchIndex
        )
        if !context.coordinator.isEditingInternal && uiView.textView.selectedRange != selectedRange {
            let maxLen = (uiView.textView.text as NSString).length
            let clamped = NSRange(
                location: min(selectedRange.location, maxLen),
                length: min(selectedRange.length, max(0, maxLen - min(selectedRange.location, maxLen)))
            )
            uiView.textView.selectedRange = clamped
        }
    }

    public final class Coordinator: NSObject, UITextViewDelegate {
        var parent: UIKitCodeEditorView
        var isEditingInternal = false
        private var highlightWorkItem: DispatchWorkItem?

        init(_ parent: UIKitCodeEditorView) {
            self.parent = parent
        }

        public func textViewDidChange(_ textView: UITextView) {
            isEditingInternal = true
            let current = textView.text ?? ""
            parent.text = current
            parent.selectedRange = textView.selectedRange

            if let container = textView.superview as? ZXEditorContainerUIView {
                container.gutterView.setNeedsDisplay()
                scheduleHighlight(in: container, text: current)
            }
            notifyCursor(textView)
            isEditingInternal = false
        }

        public func textViewDidChangeSelection(_ textView: UITextView) {
            parent.selectedRange = textView.selectedRange
            if let container = textView.superview as? ZXEditorContainerUIView {
                container.updateBracketMatch()
                container.gutterView.setNeedsDisplay()
            }
            notifyCursor(textView)
        }

        public func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            // Auto-indent on Return
            if replacement == "\n" {
                let ns = textView.text as NSString
                let lineRange = ns.lineRange(for: NSRange(location: range.location, length: 0))
                let lineText = ns.substring(with: lineRange)
                let indent = String(lineText.prefix { $0 == " " || $0 == "\t" })
                let trimmed = lineText.trimmingCharacters(in: .whitespacesAndNewlines)
                var extra = ""
                if trimmed.hasSuffix("{") || trimmed.hasSuffix(":") || trimmed.hasSuffix("(") {
                    extra = String(repeating: " ", count: parent.tabWidth)
                }
                let insert = "\n" + indent + extra
                textView.replace(textRange(in: textView, from: range) ?? textView.selectedTextRange!, withText: insert)
                return false
            }

            // Tab inserts spaces
            if replacement == "\t" {
                let spaces = String(repeating: " ", count: parent.tabWidth)
                if let tr = textRange(in: textView, from: range) {
                    textView.replace(tr, withText: spaces)
                }
                return false
            }

            // Smart bracket & quote pairing
            if parent.autoClosePairs && range.length == 0 {
                let pairs: [String: String] = ["(": ")", "[": "]", "{": "}", "\"": "\"", "'": "'"]
                if let closing = pairs[replacement], let tr = textRange(in: textView, from: range) {
                    textView.replace(tr, withText: replacement + closing)
                    textView.selectedRange = NSRange(location: range.location + 1, length: 0)
                    return false
                }
            }
            return true
        }

        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if let container = scrollView.superview as? ZXEditorContainerUIView {
                container.gutterView.contentOffsetY = scrollView.contentOffset.y
                container.gutterView.setNeedsDisplay()
            }
        }

        func performAction(_ action: EditorCommandAction, in textView: UITextView) {
            let ns = textView.text as NSString
            let sel = textView.selectedRange
            let lineRange = ns.lineRange(for: sel)
            let lineStr = ns.substring(with: lineRange)

            switch action {
            case .duplicateLine:
                let addition = lineStr.hasSuffix("\n") ? lineStr : "\n" + lineStr
                let insertAt = lineRange.location + lineRange.length
                let updated = ns.replacingCharacters(in: NSRange(location: insertAt, length: 0), with: addition)
                textView.text = updated
                textViewDidChange(textView)
            case .toggleComment:
                let prefix = (parent.language.lineCommentPrefix ?? "//") + " "
                let lines = lineStr.components(separatedBy: "\n")
                let toggled = lines.map { l -> String in
                    if l.trimmingCharacters(in: .whitespaces).isEmpty { return l }
                    if l.hasPrefix(prefix) { return String(l.dropFirst(prefix.count)) }
                    return prefix + l
                }.joined(separator: "\n")
                let updated = ns.replacingCharacters(in: lineRange, with: toggled)
                textView.text = updated
                textViewDidChange(textView)
            }
        }

        private func scheduleHighlight(in container: ZXEditorContainerUIView, text: String) {
            highlightWorkItem?.cancel()
            let delay: TimeInterval = text.utf16.count > 40_000 ? 0.12 : 0.01
            let item = DispatchWorkItem { [weak container] in
                container?.applySyntaxHighlighting()
            }
            highlightWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }

        private func notifyCursor(_ textView: UITextView) {
            let ns = textView.text as NSString
            let loc = min(textView.selectedRange.location, ns.length)
            let prefixStr = ns.substring(to: loc)
            let line = prefixStr.components(separatedBy: "\n").count
            let lastNL = prefixStr.lastIndex(of: "\n")
            let col = lastNL.map { prefixStr.distance(from: $0, to: prefixStr.endIndex) } ?? (prefixStr.count + 1)

            // Word prefix for autocomplete
            var word = ""
            for ch in prefixStr.reversed() {
                if ch.isLetter || ch.isNumber || ch == "_" {
                    word.insert(ch, at: word.startIndex)
                } else {
                    break
                }
            }
            parent.onCursorChange(line, max(1, col), word)
        }

        private func textRange(in textView: UITextView, from nsRange: NSRange) -> UITextRange? {
            guard let start = textView.position(from: textView.beginningOfDocument, offset: nsRange.location),
                  let end = textView.position(from: start, offset: nsRange.length) else { return nil }
            return textView.textRange(from: start, to: end)
        }
    }
}

// MARK: - Container + Gutter Views

public final class ZXEditorContainerUIView: UIView {
    public let gutterView = ZXEditorGutterView()
    public let textView = UITextView()

    private var currentLanguage: SourceLanguage = .plainText
    private var currentPalette: IDEThemePalette = .dark
    private var currentFont: UIFont = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    private var currentDiagnostics: [Diagnostic] = []
    private var currentMatches: [NSRange] = []
    private var currentActiveMatchIndex: Int = 0
    private var currentCollapsedStarts: Set<Int> = []
    private var currentFoldRegions: [FoldRegion] = []
    private var lastHighlightedText: String = ""

    private let gutterWidth: CGFloat = 62

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        addSubview(gutterView)
        addSubview(textView)

        textView.autocapitalizationType = .none
        textView.autocorrectionType = .no
        textView.spellCheckingType = .no
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.smartInsertDeleteType = .no
        textView.alwaysBounceVertical = true
        textView.keyboardDismissMode = .interactive
        textView.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 80, right: 16)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        gutterView.frame = CGRect(x: 0, y: 0, width: gutterWidth, height: bounds.height)
        textView.frame = CGRect(x: gutterWidth, y: 0, width: max(0, bounds.width - gutterWidth), height: bounds.height)
    }

    func configure(
        text: String?,
        language: SourceLanguage,
        palette: IDEThemePalette,
        font: UIFont,
        wordWrap: Bool,
        diagnostics: [Diagnostic],
        breakpoints: Set<Int>,
        foldRegions: [FoldRegion],
        collapsedFoldStarts: Set<Int>,
        matches: [NSRange],
        activeMatchIndex: Int
    ) {
        let themeChanged = currentPalette.mode != palette.mode || currentFont != font
        currentLanguage = language
        currentPalette = palette
        currentFont = font
        currentDiagnostics = diagnostics
        currentMatches = matches
        currentActiveMatchIndex = activeMatchIndex
        currentFoldRegions = foldRegions
        currentCollapsedStarts = collapsedFoldStarts

        backgroundColor = palette.uiEditorBackground
        textView.backgroundColor = palette.uiEditorBackground
        textView.tintColor = UIColor(palette.accent)
        textView.keyboardAppearance = palette.mode == .dark ? .dark : .light
        textView.textContainer.widthTracksTextView = wordWrap
        if !wordWrap {
            textView.textContainer.size = CGSize(width: 100_000, height: CGFloat.greatestFiniteMagnitude)
        }

        gutterView.backgroundColor = palette.uiGutterBackground
        gutterView.palette = palette
        gutterView.font = font
        gutterView.textView = textView
        gutterView.breakpoints = breakpoints
        gutterView.diagnosticLines = Dictionary(grouping: diagnostics, by: { $0.line }).mapValues {
            $0.map(\.severity).max() ?? .note
        }
        gutterView.foldRegions = foldRegions
        gutterView.collapsedFoldStarts = collapsedFoldStarts
        gutterView.setNeedsDisplay()

        if let text {
            let sel = textView.selectedRange
            textView.text = text
            textView.font = font
            textView.selectedRange = sel
            applySyntaxHighlighting()
        } else if themeChanged || lastHighlightedText != (textView.text ?? "") {
            applySyntaxHighlighting()
        } else {
            applyTransientAttributes()
        }
    }

    func applySyntaxHighlighting() {
        let source = textView.text ?? ""
        lastHighlightedText = source
        let sel = textView.selectedRange
        let storage = textView.textStorage
        let full = NSRange(location: 0, length: storage.length)
        storage.beginEditing()
        storage.addAttribute(.font, value: currentFont, range: full)
        SyntaxHighlighter.applyHighlighting(
            to: storage,
            source: source,
            range: full,
            language: currentLanguage,
            palette: currentPalette,
            diagnostics: currentDiagnostics
        )
        applyFoldCollapseAttributes(to: storage, source: source)
        storage.endEditing()
        textView.selectedRange = sel
        applyTransientAttributes()
    }

    private func applyFoldCollapseAttributes(to storage: NSMutableAttributedString, source: String) {
        guard !currentCollapsedStarts.isEmpty else { return }
        let lines = (source as NSString).components(separatedBy: "\n")
        var lineStartOffsets: [Int] = []
        var offset = 0
        for l in lines {
            lineStartOffsets.append(offset)
            offset += (l as NSString).length + 1
        }

        for region in currentFoldRegions where currentCollapsedStarts.contains(region.startLine) {
            let hideStartLine = region.startLine + 1
            let hideEndLine = min(region.endLine, lines.count)
            guard hideStartLine <= hideEndLine, hideStartLine - 1 < lineStartOffsets.count else { continue }
            let startChar = lineStartOffsets[hideStartLine - 1]
            let endChar = hideEndLine < lineStartOffsets.count ? lineStartOffsets[hideEndLine] : storage.length
            let len = max(0, endChar - startChar)
            if startChar + len <= storage.length && len > 0 {
                let foldedRange = NSRange(location: startChar, length: len)
                storage.addAttribute(.font, value: UIFont.systemFont(ofSize: 0.01), range: foldedRange)
                storage.addAttribute(.foregroundColor, value: UIColor.clear, range: foldedRange)
            }
        }
    }

    func applyTransientAttributes() {
        let storage = textView.textStorage
        let full = NSRange(location: 0, length: storage.length)
        storage.removeAttribute(.backgroundColor, range: full)
        for (idx, match) in currentMatches.enumerated() where match.location + match.length <= storage.length {
            let color = idx == currentActiveMatchIndex
                ? UIColor.systemOrange.withAlphaComponent(0.45)
                : UIColor.systemYellow.withAlphaComponent(0.24)
            storage.addAttribute(.backgroundColor, value: color, range: match)
        }
        updateBracketMatch()
    }

    func updateBracketMatch() {
        let ns = (textView.text ?? "") as NSString
        let loc = textView.selectedRange.location
        guard ns.length > 0 else { return }

        let openSet: [unichar: unichar] = [40: 41, 91: 93, 123: 125] // () [] {}
        let closeSet: [unichar: unichar] = [41: 40, 93: 91, 125: 123]

        let checkIdx = loc < ns.length ? loc : max(0, loc - 1)
        let ch = ns.character(at: checkIdx)

        var partnerIdx: Int?
        if let target = openSet[ch] {
            var depth = 0
            var i = checkIdx
            while i < ns.length && i < checkIdx + 8000 {
                let c = ns.character(at: i)
                if c == ch { depth += 1 }
                else if c == target {
                    depth -= 1
                    if depth == 0 { partnerIdx = i; break }
                }
                i += 1
            }
        } else if let target = closeSet[ch] {
            var depth = 0
            var i = checkIdx
            while i >= 0 && i > checkIdx - 8000 {
                let c = ns.character(at: i)
                if c == ch { depth += 1 }
                else if c == target {
                    depth -= 1
                    if depth == 0 { partnerIdx = i; break }
                }
                i -= 1
            }
        }

        if let partnerIdx {
            let storage = textView.textStorage
            storage.addAttribute(.backgroundColor, value: currentPalette.uiSelectionMatch, range: NSRange(location: checkIdx, length: 1))
            storage.addAttribute(.backgroundColor, value: currentPalette.uiSelectionMatch, range: NSRange(location: partnerIdx, length: 1))
        }
    }

    func scrollToLine(_ line: Int) {
        let ns = (textView.text ?? "") as NSString
        let lines = ns.components(separatedBy: "\n")
        let targetIdx = max(0, min(line - 1, lines.count - 1))
        var offset = 0
        for i in 0..<targetIdx {
            offset += (lines[i] as NSString).length + 1
        }
        let range = NSRange(location: min(offset, ns.length), length: 0)
        textView.selectedRange = range
        textView.scrollRangeToVisible(range)
        gutterView.setNeedsDisplay()
    }
}

public final class ZXEditorGutterView: UIView {
    var palette: IDEThemePalette = .dark
    var font: UIFont = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
    weak var textView: UITextView?
    var contentOffsetY: CGFloat = 0
    var breakpoints: Set<Int> = []
    var diagnosticLines: [Int: DiagnosticSeverity] = [:]
    var foldRegions: [FoldRegion] = []
    var collapsedFoldStarts: Set<Int> = []
    var onTapLine: ((Int) -> Void)?
    var onTapFold: ((Int) -> Void)?

    private var renderedLines: [(line: Int, y: CGFloat, height: CGFloat)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        let point = recognizer.location(in: self)
        guard let hit = renderedLines.first(where: { point.y >= $0.y && point.y <= $0.y + max($0.height, 18) }) else { return }
        if point.x >= bounds.width - 18, foldRegions.contains(where: { $0.startLine == hit.line }) {
            onTapFold?(hit.line)
        } else {
            onTapLine?(hit.line)
        }
    }

    public override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let textView else { return }
        ctx.setFillColor(palette.uiGutterBackground.cgColor)
        ctx.fill(rect)

        // Right separator border
        ctx.setFillColor(UIColor(palette.border).cgColor)
        ctx.fill(CGRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height))

        let layoutManager = textView.layoutManager
        let textContainer = textView.textContainer
        let ns = (textView.text ?? "") as NSString
        let topInset = textView.textContainerInset.top - textView.contentOffset.y

        let numFont = UIFont.monospacedDigitSystemFont(ofSize: max(10, font.pointSize - 2), weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: numFont,
            .foregroundColor: palette.uiGutterText
        ]

        var lineNumber = 1
        var index = 0
        renderedLines.removeAll(keepingCapacity: true)

        let foldStarts = Set(foldRegions.map(\.startLine))

        while index <= ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            var lineRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            if lineRect.height == 0 {
                lineRect.size.height = font.lineHeight
            }
            let y = lineRect.minY + topInset

            if y + lineRect.height >= -20 && y <= bounds.height + 20 {
                renderedLines.append((lineNumber, y, lineRect.height))

                if breakpoints.contains(lineNumber) {
                    let bpRect = CGRect(x: 4, y: y + (font.lineHeight - 10) / 2, width: 10, height: 10)
                    ctx.setFillColor(UIColor.systemBlue.cgColor)
                    ctx.fillEllipse(in: bpRect)
                }

                if let sev = diagnosticLines[lineNumber] {
                    let badgeColor: UIColor = sev == .error ? .systemRed : (sev == .warning ? .systemYellow : .systemTeal)
                    let badgeRect = CGRect(x: 5, y: y + (font.lineHeight - 8) / 2, width: 8, height: 8)
                    ctx.setFillColor(badgeColor.cgColor)
                    ctx.fill(badgeRect)
                }

                let numStr = "\(lineNumber)" as NSString
                let numSize = numStr.size(withAttributes: attrs)
                numStr.draw(at: CGPoint(x: bounds.width - 20 - numSize.width, y: y + 1), withAttributes: attrs)

                if foldStarts.contains(lineNumber) {
                    let isCollapsed = collapsedFoldStarts.contains(lineNumber)
                    let symbol = (isCollapsed ? "▸" : "▾") as NSString
                    symbol.draw(at: CGPoint(x: bounds.width - 14, y: y + 1), withAttributes: attrs)
                }
            }

            if lineRange.length == 0 { break }
            index = NSMaxRange(lineRange)
            if index == ns.length && !ns.substring(with: lineRange).hasSuffix("\n") {
                break
            }
            lineNumber += 1
        }
    }
}
