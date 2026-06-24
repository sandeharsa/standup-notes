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

    // MARK: - Keyboard shortcuts

    /// Handle editing/formatting shortcuts here so they work even though this is
    /// a menu-bar (accessory) app whose panel can be key while another app is
    /// active. performKeyEquivalent is consulted before the main menu, so these
    /// are the source of truth; the main menu mirrors them for discoverability.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.type == .keyDown else { return super.performKeyEquivalent(with: event) }

        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.contains(.command) else { return super.performKeyEquivalent(with: event) }

        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let onlyCmd = mods == [.command]
        let cmdShift = mods == [.command, .shift]

        // Standard editing (no Edit menu exists to provide these).
        if onlyCmd {
            switch key {
            case "a": selectAll(nil); return true
            case "c": copy(nil); return true
            case "v": paste(nil); return true
            case "x": cut(nil); return true
            case "z": undoManager?.undo(); return true
            default: break
            }
        }
        if cmdShift, key == "z" { undoManager?.redo(); return true }

        // Apple Notes–style formatting (expressed as markdown).
        if onlyCmd {
            switch key {
            case "b": wrapSelection(with: "**"); return true   // Bold
            case "i": wrapSelection(with: "*"); return true    // Italic
            default: break
            }
        }
        if cmdShift {
            switch key {
            case "x": wrapSelection(with: "~~"); return true    // Strikethrough
            case "t": setLinePrefix("# "); return true          // Title
            case "h": setLinePrefix("## "); return true         // Heading
            case "j": setLinePrefix("### "); return true        // Subheading
            case "7": setLinePrefix("- "); return true          // Bulleted list
            case "b": setLinePrefix(""); return true            // Body (clear)
            case "l": toggleChecklistOnSelection(); return true // Checklist
            default: break
            }
        }

        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Menu actions (mirror the shortcuts above)

    @objc func formatBold(_ sender: Any?) { wrapSelection(with: "**") }
    @objc func formatItalic(_ sender: Any?) { wrapSelection(with: "*") }
    @objc func formatStrikethrough(_ sender: Any?) { wrapSelection(with: "~~") }
    @objc func formatChecklist(_ sender: Any?) { toggleChecklistOnSelection() }
    @objc func formatTitle(_ sender: Any?) { setLinePrefix("# ") }
    @objc func formatHeading(_ sender: Any?) { setLinePrefix("## ") }
    @objc func formatSubheading(_ sender: Any?) { setLinePrefix("### ") }
    @objc func formatBulletList(_ sender: Any?) { setLinePrefix("- ") }
    @objc func formatBody(_ sender: Any?) { setLinePrefix("") }

    // MARK: - Formatting helpers

    /// Wrap (or unwrap) the current selection with an inline marker like `**`.
    private func wrapSelection(with marker: String) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let ns = storage.string as NSString
        let markerLen = (marker as NSString).length

        if sel.length == 0 {
            let pair = marker + marker
            if shouldChangeText(in: sel, replacementString: pair) {
                storage.replaceCharacters(in: sel, with: pair)
                didChangeText()
                setSelectedRange(NSRange(location: sel.location + markerLen, length: 0))
            }
            return
        }

        let selected = ns.substring(with: sel)
        if selected.hasPrefix(marker), selected.hasSuffix(marker),
           selected.count >= marker.count * 2 {
            let inner = String(selected.dropFirst(marker.count).dropLast(marker.count))
            if shouldChangeText(in: sel, replacementString: inner) {
                storage.replaceCharacters(in: sel, with: inner)
                didChangeText()
                setSelectedRange(NSRange(location: sel.location, length: (inner as NSString).length))
            }
        } else {
            let wrapped = marker + selected + marker
            if shouldChangeText(in: sel, replacementString: wrapped) {
                storage.replaceCharacters(in: sel, with: wrapped)
                didChangeText()
                setSelectedRange(NSRange(location: sel.location + markerLen, length: (selected as NSString).length))
            }
        }
    }

    /// Replace the leading block marker (heading/bullet/checklist/quote) on each
    /// selected line with `prefix`. An empty prefix just clears it.
    private func setLinePrefix(_ prefix: String) {
        guard let storage = textStorage else { return }
        let ns = storage.string as NSString
        let linesRange = ns.lineRange(for: selectedRange())
        let segment = ns.substring(with: linesRange)

        let hasTrailingNewline = segment.hasSuffix("\n")
        var lines = segment.components(separatedBy: "\n")
        if hasTrailingNewline { lines.removeLast() }

        let transformed = lines.map { line -> String in
            if prefix.isEmpty, line.trimmingCharacters(in: .whitespaces).isEmpty { return line }
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            let rest = Self.stripLeadingMarkdownPrefix(String(line.dropFirst(indent.count)))
            return indent + prefix + rest
        }

        var result = transformed.joined(separator: "\n")
        if hasTrailingNewline { result += "\n" }

        if shouldChangeText(in: linesRange, replacementString: result) {
            storage.replaceCharacters(in: linesRange, with: result)
            didChangeText()
        }
    }

    private static let prefixStripRegexes: [NSRegularExpression] = [
        "^#{1,6}\\s+", "^[-*]\\s\\[[ xX]\\]\\s", "^[-*]\\s", "^>\\s?"
    ].compactMap { try? NSRegularExpression(pattern: $0) }

    private static func stripLeadingMarkdownPrefix(_ s: String) -> String {
        let ns = s as NSString
        for regex in prefixStripRegexes {
            if let m = regex.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)),
               m.range.location == 0 {
                return ns.substring(from: m.range.length)
            }
        }
        return s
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
