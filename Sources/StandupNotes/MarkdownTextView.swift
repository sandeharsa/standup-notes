import AppKit

/// Plain-text editor that lives-highlights markdown and gives checklist items
/// (`- [ ]` / `- [x]`) clickable, toggleable checkboxes.
final class MarkdownTextView: NSTextView {

    let baseFontSize: CGFloat = 14

    // Patterns are matched per-line (single-line strings), so ^ / $ anchor the
    // whole line without needing .anchorsMatchLines.
    private static let headerRegex = try! NSRegularExpression(pattern: "^(#{1,6})\\s+.*$")
    private static let checklistRegex = try! NSRegularExpression(pattern: "^(\\s*)([-*])\\s\\[([ xX])\\]\\s?(.*)$")
    private static let bulletRegex = try! NSRegularExpression(pattern: "^(\\s*)([-*])\\s+")
    private static let quoteRegex = try! NSRegularExpression(pattern: "^(\\s*)(>)\\s?")
    private static let boldRegex = try! NSRegularExpression(pattern: "\\*\\*([^*]+?)\\*\\*")
    private static let codeRegex = try! NSRegularExpression(pattern: "`([^`]+?)`")
    // Captures a leading list marker (checklist or bullet) and the remaining content.
    private static let listContinuationRegex = try! NSRegularExpression(
        pattern: "^(\\s*(?:[-*]\\s\\[[ xX]\\]\\s|[-*]\\s))(.*)$")

    // MARK: - Editing hooks

    override func didChangeText() {
        super.didChangeText()
        applyHighlighting()
    }

    /// Re-apply all syntax styling. Cheap enough to run on every keystroke for
    /// note-sized documents. Only touches attributes, not characters.
    func applyHighlighting() {
        guard let storage = textStorage else { return }
        let nsText = storage.string as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        storage.beginEditing()
        storage.setAttributes([
            .font: NSFont.systemFont(ofSize: baseFontSize),
            .foregroundColor: NSColor.textColor
        ], range: fullRange)

        nsText.enumerateSubstrings(in: fullRange, options: .byLines) { line, lineRange, _, _ in
            guard let line = line else { return }
            self.highlight(line: line, lineRange: lineRange, in: storage)
        }

        applyInline(regex: Self.boldRegex, to: storage, fullRange: fullRange) { range in
            storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: self.baseFontSize), range: range)
        }
        applyInline(regex: Self.codeRegex, to: storage, fullRange: fullRange) { range in
            storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: self.baseFontSize, weight: .regular), range: range)
            storage.addAttribute(.foregroundColor, value: NSColor.systemPink, range: range)
        }

        storage.endEditing()
    }

    private func highlight(line: String, lineRange: NSRange, in storage: NSTextStorage) {
        let ns = line as NSString
        let whole = NSRange(location: 0, length: ns.length)

        // Headers: bold and progressively larger toward H1.
        if let m = Self.headerRegex.firstMatch(in: line, range: whole) {
            let level = m.range(at: 1).length
            let size = baseFontSize + CGFloat(7 - min(level, 6)) * 1.6
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: lineRange)
            return
        }

        // Checklist items.
        if let m = Self.checklistRegex.firstMatch(in: line, range: whole) {
            let bulletLocal = m.range(at: 2).location
            let stateRange = m.range(at: 3)
            let markerEndLocal = stateRange.location + stateRange.length + 1 // past the ']'
            let markerGlobal = NSRange(location: lineRange.location + bulletLocal,
                                       length: markerEndLocal - bulletLocal)
            let checked = ns.substring(with: stateRange).lowercased() == "x"

            storage.addAttribute(.foregroundColor,
                                 value: checked ? NSColor.systemGreen : NSColor.secondaryLabelColor,
                                 range: markerGlobal)
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: baseFontSize, weight: .semibold), range: markerGlobal)

            if checked {
                let contentLocal = m.range(at: 4)
                let contentGlobal = NSRange(location: lineRange.location + contentLocal.location,
                                            length: contentLocal.length)
                if contentGlobal.length > 0 {
                    storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: contentGlobal)
                    storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: contentGlobal)
                }
            }
            return
        }

        // Plain bullets.
        if let m = Self.bulletRegex.firstMatch(in: line, range: whole) {
            let bullet = m.range(at: 2)
            let global = NSRange(location: lineRange.location + bullet.location, length: bullet.length)
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: global)
            return
        }

        // Block quotes.
        if Self.quoteRegex.firstMatch(in: line, range: whole) != nil {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: lineRange)
            let italic = NSFontManager.shared.convert(NSFont.systemFont(ofSize: baseFontSize), toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: italic, range: lineRange)
        }
    }

    private func applyInline(regex: NSRegularExpression, to storage: NSTextStorage,
                             fullRange: NSRange, apply: (NSRange) -> Void) {
        regex.enumerateMatches(in: storage.string, range: fullRange) { match, _, _ in
            guard let inner = match?.range(at: 1) else { return }
            apply(inner)
        }
    }

    // MARK: - Click to toggle checkbox

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let index = characterIndexForInsertion(at: point)
        if toggleCheckboxIfHit(at: index) { return }
        super.mouseDown(with: event)
    }

    /// If `index` falls within the checkbox marker region of a checklist line,
    /// flip its state and return true (consuming the click).
    private func toggleCheckboxIfHit(at index: Int) -> Bool {
        guard let storage = textStorage, storage.length > 0 else { return false }
        let nsText = storage.string as NSString
        let clamped = min(index, nsText.length)
        let lineRange = nsText.lineRange(for: NSRange(location: clamped, length: 0))
        let line = nsText.substring(with: lineRange)
        let ns = line as NSString

        guard let m = Self.checklistRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            return false
        }
        let stateRange = m.range(at: 3)
        let bracketEndGlobal = lineRange.location + stateRange.location + stateRange.length + 1
        guard index <= bracketEndGlobal else { return false } // clicked the text, not the box

        let stateGlobal = NSRange(location: lineRange.location + stateRange.location, length: stateRange.length)
        let current = nsText.substring(with: stateGlobal).lowercased()
        let replacement = current == "x" ? " " : "x"

        if shouldChangeText(in: stateGlobal, replacementString: replacement) {
            storage.replaceCharacters(in: stateGlobal, with: replacement)
            didChangeText()
        }
        return true
    }

    // MARK: - Keyboard: Cmd-L toggles checklist on selected line(s)

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command),
           event.charactersIgnoringModifiers?.lowercased() == "l" {
            toggleChecklistOnSelection()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    private func toggleChecklistOnSelection() {
        guard let storage = textStorage else { return }
        let nsText = storage.string as NSString
        let linesRange = nsText.lineRange(for: selectedRange())
        let segment = nsText.substring(with: linesRange)

        let hasTrailingNewline = segment.hasSuffix("\n")
        var lines = segment.components(separatedBy: "\n")
        if hasTrailingNewline { lines.removeLast() }

        var transformed = lines.map(transformLineToggle).joined(separator: "\n")
        if hasTrailingNewline { transformed += "\n" }

        if shouldChangeText(in: linesRange, replacementString: transformed) {
            storage.replaceCharacters(in: linesRange, with: transformed)
            didChangeText()
        }
    }

    private func transformLineToggle(_ line: String) -> String {
        let ns = line as NSString
        let whole = NSRange(location: 0, length: ns.length)

        if let m = Self.checklistRegex.firstMatch(in: line, range: whole) {
            let stateRange = m.range(at: 3)
            let newState = ns.substring(with: stateRange).lowercased() == "x" ? " " : "x"
            let mutable = NSMutableString(string: line)
            mutable.replaceCharacters(in: stateRange, with: newState)
            return mutable as String
        }

        if line.trimmingCharacters(in: .whitespaces).isEmpty { return line }

        let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        var rest = String(line.dropFirst(indent.count))
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") {
            rest = String(rest.dropFirst(2))
        }
        return indent + "- [ ] " + rest
    }

    // MARK: - List auto-continuation on Return

    override func insertNewline(_ sender: Any?) {
        let nsText = string as NSString
        let caret = selectedRange().location
        let lineRange = nsText.lineRange(for: NSRange(location: min(caret, nsText.length), length: 0))
        let line = nsText.substring(with: lineRange)
        let ns = line as NSString

        guard let m = Self.listContinuationRegex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else {
            super.insertNewline(sender)
            return
        }

        let prefix = ns.substring(with: m.range(at: 1))
        let content = ns.substring(with: m.range(at: 2))

        // Empty list item + Return ends the list (clear the marker).
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            if shouldChangeText(in: lineRange, replacementString: "") {
                textStorage?.replaceCharacters(in: lineRange, with: "")
                didChangeText()
            }
            return
        }

        super.insertNewline(sender)
        // New checklist items always start unchecked.
        let newPrefix = prefix
            .replacingOccurrences(of: "[x]", with: "[ ]")
            .replacingOccurrences(of: "[X]", with: "[ ]")
        insertText(newPrefix, replacementRange: selectedRange())
    }
}
