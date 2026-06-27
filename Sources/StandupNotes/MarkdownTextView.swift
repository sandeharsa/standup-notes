import AppKit

/// Plain-text editor that renders markdown nicely while keeping the underlying
/// text storage (and clipboard copies) as raw markdown.
///
/// Rendering is purely presentational: syntax markers (`#`, `**`, `` ` ``, and
/// the `- [ ]` checklist marker) are hidden at the glyph-generation stage, and
/// checkbox / bullet symbols are drawn in a left gutter. The characters all
/// remain in `textStorage`, so saving and copying yield full markdown.
final class MarkdownTextView: NSTextView, NSLayoutManagerDelegate {

    let baseFontSize: CGFloat = 14

    /// Extra spacing between lines, to match Apple Notes' roomier line height.
    private let lineSpacing: CGFloat = 7

    /// Width reserved on the left of list lines for the drawn checkbox/bullet.
    /// Sized so the ~16pt symbol sits about a space-width from the text.
    private let gutterWidth: CGFloat = 22

    /// Nudge the symbol right so its left edge lines up with heading text (which
    /// has a small left side bearing) rather than the raw container edge.
    private let symbolXOffset: CGFloat = 2

    /// Character indexes whose glyphs should be hidden (zero-width) when drawn.
    private var hiddenCharacterIndexes = IndexSet()

    /// A list line that needs a symbol drawn in the gutter.
    private struct GutterItem {
        let lineRange: NSRange
        /// A *visible* character index on the line's first visual line. We anchor
        /// the symbol to this rather than the line's first glyph, which is the
        /// hidden marker — leading hidden (`.null`) glyphs get folded onto the
        /// previous line's fragment and would misplace the symbol.
        let anchorCharIndex: Int
        /// Global index of the checkbox state char (the space or x); -1 for bullets.
        let stateCharIndex: Int
        /// `true`/`false` for a checked/unchecked checkbox, `nil` for a bullet.
        let checked: Bool?
    }
    private var gutterItems: [GutterItem] = []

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
    /// note-sized documents. Only touches attributes; never the characters.
    func applyHighlighting() {
        guard let storage = textStorage else { return }
        let nsText = storage.string as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)

        hiddenCharacterIndexes = IndexSet()
        gutterItems = []

        let baseStyle = NSMutableParagraphStyle()
        baseStyle.lineSpacing = lineSpacing

        storage.beginEditing()
        storage.setAttributes([
            .font: NSFont.systemFont(ofSize: baseFontSize),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: baseStyle
        ], range: fullRange)

        nsText.enumerateSubstrings(in: fullRange, options: .byLines) { line, lineRange, _, _ in
            guard let line = line else { return }
            self.highlight(line: line, lineRange: lineRange, in: storage)
        }

        // Inline styles: style the inner text and hide the surrounding markers.
        applyInline(regex: Self.boldRegex, to: storage, fullRange: fullRange) { inner in
            storage.addAttribute(.font, value: NSFont.boldSystemFont(ofSize: self.baseFontSize), range: inner)
        }
        applyInline(regex: Self.codeRegex, to: storage, fullRange: fullRange) { inner in
            storage.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: self.baseFontSize, weight: .regular), range: inner)
            storage.addAttribute(.foregroundColor, value: NSColor.systemPink, range: inner)
        }

        storage.endEditing()

        // Force glyph regeneration so the hidden ranges take effect.
        if let lm = layoutManager {
            lm.invalidateGlyphs(forCharacterRange: fullRange, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: fullRange, actualCharacterRange: nil)
        }
        needsDisplay = true
    }

    /// Mark a character range as hidden (its glyphs render zero-width).
    private func hide(_ range: NSRange) {
        guard range.length > 0 else { return }
        hiddenCharacterIndexes.insert(integersIn: range.location ..< (range.location + range.length))
    }

    /// Reserve the left gutter for a drawn symbol by indenting the paragraph.
    private func applyGutterIndent(lineRange: NSRange, in storage: NSTextStorage) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.firstLineHeadIndent = gutterWidth
        style.headIndent = gutterWidth
        let paragraph = (storage.string as NSString).paragraphRange(for: lineRange)
        storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
    }

    private func highlight(line: String, lineRange: NSRange, in storage: NSTextStorage) {
        let ns = line as NSString
        let whole = NSRange(location: 0, length: ns.length)

        // Headers: hide the `#`s, render the text large and bold.
        if let m = Self.headerRegex.firstMatch(in: line, range: whole) {
            let level = m.range(at: 1).length
            let size = baseFontSize + CGFloat(7 - min(level, 6)) * 1.6
            storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .bold), range: lineRange)

            // Hide the leading "#"s plus the following whitespace.
            var prefixLen = m.range(at: 1).length
            while prefixLen < ns.length {
                let c = ns.character(at: prefixLen)
                if c == 32 || c == 9 { prefixLen += 1 } else { break }
            }
            hide(NSRange(location: lineRange.location, length: prefixLen))
            return
        }

        // Checklist items: hide `- [ ] `, draw a checkbox in the gutter.
        if let m = Self.checklistRegex.firstMatch(in: line, range: whole) {
            let bulletLocal = m.range(at: 2).location
            let stateRange = m.range(at: 3)
            let markerEndLocal = stateRange.location + stateRange.length + 1 // past the ']'
            let contentLocal = m.range(at: 4)
            let checked = ns.substring(with: stateRange).lowercased() == "x"
            let isEmpty = contentLocal.length == 0

            // Hide the whole "- [ ] " prefix (including the trailing space) so the
            // content starts exactly at the gutter indent — matching wrapped
            // lines. For an empty item keep the trailing space visible so the line
            // keeps its height (a line of only hidden glyphs collapses).
            let hideEndLocal = isEmpty ? markerEndLocal : contentLocal.location
            hide(NSRange(location: lineRange.location + bulletLocal, length: hideEndLocal - bulletLocal))
            applyGutterIndent(lineRange: lineRange, in: storage)

            // Anchor on the first visible glyph of the line.
            let anchorLocal = isEmpty ? markerEndLocal : contentLocal.location
            gutterItems.append(GutterItem(lineRange: lineRange,
                                          anchorCharIndex: lineRange.location + anchorLocal,
                                          stateCharIndex: lineRange.location + stateRange.location,
                                          checked: checked))

            if checked, contentLocal.length > 0 {
                let contentGlobal = NSRange(location: lineRange.location + contentLocal.location,
                                            length: contentLocal.length)
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: contentGlobal)
                storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: contentGlobal)
            }
            return
        }

        // Plain bullets: hide `- `, draw a bullet dot in the gutter.
        if let m = Self.bulletRegex.firstMatch(in: line, range: whole) {
            let bulletLocal = m.range(at: 2).location
            var prefixLen = bulletLocal + 1
            while prefixLen < ns.length {
                let c = ns.character(at: prefixLen)
                if c == 32 || c == 9 { prefixLen += 1 } else { break }
            }
            hide(NSRange(location: lineRange.location + bulletLocal, length: prefixLen - bulletLocal))
            applyGutterIndent(lineRange: lineRange, in: storage)
            gutterItems.append(GutterItem(lineRange: lineRange,
                                          anchorCharIndex: lineRange.location + prefixLen,
                                          stateCharIndex: -1,
                                          checked: nil))
            return
        }

        // Block quotes.
        if Self.quoteRegex.firstMatch(in: line, range: whole) != nil {
            storage.addAttribute(.foregroundColor, value: NSColor.secondaryLabelColor, range: lineRange)
            let italic = NSFontManager.shared.convert(NSFont.systemFont(ofSize: baseFontSize), toHaveTrait: .italicFontMask)
            storage.addAttribute(.font, value: italic, range: lineRange)
        }
    }

    /// Style the inner capture group and hide the marker characters around it.
    private func applyInline(regex: NSRegularExpression, to storage: NSTextStorage,
                             fullRange: NSRange, apply: (NSRange) -> Void) {
        regex.enumerateMatches(in: storage.string, range: fullRange) { match, _, _ in
            guard let match = match else { return }
            let full = match.range(at: 0)
            let inner = match.range(at: 1)
            guard inner.location != NSNotFound, full.location != NSNotFound else { return }
            apply(inner)
            hide(NSRange(location: full.location, length: inner.location - full.location))
            let innerEnd = inner.location + inner.length
            hide(NSRange(location: innerEnd, length: full.location + full.length - innerEnd))
        }
    }

    // MARK: - Glyph hiding & gutter drawing

    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
                       characterIndexes: UnsafePointer<Int>,
                       font: NSFont,
                       forGlyphRange glyphRange: NSRange) -> Int {
        guard !hiddenCharacterIndexes.isEmpty else { return 0 }

        var touchesHidden = false
        for i in 0 ..< glyphRange.length where hiddenCharacterIndexes.contains(characterIndexes[i]) {
            touchesHidden = true
            break
        }
        guard touchesHidden else { return 0 }

        let count = glyphRange.length
        let newProps = UnsafeMutablePointer<NSLayoutManager.GlyphProperty>.allocate(capacity: count)
        defer { newProps.deallocate() }
        for i in 0 ..< count {
            newProps[i] = hiddenCharacterIndexes.contains(characterIndexes[i]) ? .null : properties[i]
        }
        layoutManager.setGlyphs(glyphs, properties: newProps, characterIndexes: characterIndexes,
                                font: font, forGlyphRange: glyphRange)
        return count
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawGutterSymbols()
    }

    /// Apple Notes' checked-circle gold.
    private static let checkedFillColor = NSColor(srgbRed: 0.96, green: 0.78, blue: 0.25, alpha: 1.0)

    /// Frame of the symbol for a list line, centered on the text's cap height of
    /// its first visual line. Shared by drawing and click hit-testing.
    private func symbolBox(for item: GutterItem) -> NSRect? {
        guard let lm = layoutManager, textContainer != nil,
              let storage = textStorage, storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let anchor = max(item.lineRange.location, min(item.anchorCharIndex, storage.length - 1))
        let glyphRange = lm.glyphRange(forCharacterRange: NSRange(location: anchor, length: 1),
                                       actualCharacterRange: nil)
        guard glyphRange.length > 0 else { return nil }

        let fragment = lm.lineFragmentRect(forGlyphAt: glyphRange.location, effectiveRange: nil)
        let glyphLocation = lm.location(forGlyphAt: glyphRange.location)
        let baselineY = origin.y + fragment.minY + glyphLocation.y
        let textCenterY = baselineY - NSFont.systemFont(ofSize: baseFontSize).capHeight / 2

        let boxSize: CGFloat = 16
        return NSRect(x: origin.x + symbolXOffset,
                      y: textCenterY - boxSize / 2,
                      width: boxSize, height: boxSize)
    }

    private func drawGutterSymbols() {
        for item in gutterItems {
            guard let box = symbolBox(for: item) else { continue }
            drawSymbol(for: item, in: box)
        }
    }

    private func drawSymbol(for item: GutterItem, in box: NSRect) {
        guard let checked = item.checked else {
            // Plain bullet: a small filled dot.
            let dotSize: CGFloat = 5
            let dot = NSRect(x: box.midX - dotSize / 2, y: box.midY - dotSize / 2,
                             width: dotSize, height: dotSize)
            NSColor.secondaryLabelColor.setFill()
            NSBezierPath(ovalIn: dot).fill()
            return
        }

        if checked {
            Self.checkedFillColor.setFill()
            NSBezierPath(ovalIn: box).fill()
            drawCheckmark(in: box, color: .white)
        } else {
            let ring = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            NSColor.tertiaryLabelColor.setStroke()
            ring.stroke()
        }
    }

    /// Draw a checkmark tick inside `box` (view is flipped, so larger y is lower).
    private func drawCheckmark(in box: NSRect, color: NSColor) {
        let w = box.width, h = box.height
        let path = NSBezierPath()
        path.move(to: NSPoint(x: box.minX + 0.28 * w, y: box.minY + 0.52 * h))
        path.line(to: NSPoint(x: box.minX + 0.43 * w, y: box.minY + 0.67 * h))
        path.line(to: NSPoint(x: box.minX + 0.73 * w, y: box.minY + 0.34 * h))
        path.lineWidth = max(1.6, w * 0.12)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
    }

    // MARK: - Click to toggle checkbox

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let item = checkboxItem(at: point) {
            toggleCheckbox(item)
            return
        }
        super.mouseDown(with: event)
    }

    /// Hit-test the drawn checkbox (the gutter region of a checklist line).
    private func checkboxItem(at point: NSPoint) -> GutterItem? {
        for item in gutterItems where item.checked != nil {
            guard let box = symbolBox(for: item) else { continue }
            // Generous target: the whole gutter to the left of the text.
            let hit = NSRect(x: 0, y: box.minY - 4,
                             width: box.maxX + 2, height: box.height + 8)
            if hit.contains(point) { return item }
        }
        return nil
    }

    private func toggleCheckbox(_ item: GutterItem) {
        guard let storage = textStorage,
              item.stateCharIndex >= 0, item.stateCharIndex < storage.length else { return }
        let range = NSRange(location: item.stateCharIndex, length: 1)
        let current = (storage.string as NSString).substring(with: range).lowercased()
        guard current == "x" || current == " " else { return }
        let replacement = current == "x" ? " " : "x"

        if shouldChangeText(in: range, replacementString: replacement) {
            storage.replaceCharacters(in: range, with: replacement)
            didChangeText()
        }
    }

    // MARK: - Test hooks (used by SelfTest)

    /// Center point of the first checkbox symbol, in view coordinates.
    func firstCheckboxCenterForTesting() -> NSPoint? {
        for item in gutterItems where item.checked != nil {
            if let box = symbolBox(for: item) { return NSPoint(x: box.midX, y: box.midY) }
        }
        return nil
    }

    /// Simulate a click at `point`; returns true if it toggled a checkbox.
    func simulateClickForTesting(at point: NSPoint) -> Bool {
        guard let item = checkboxItem(at: point) else { return false }
        toggleCheckbox(item)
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
        let wasCaret = selectedRange().length == 0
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

            // Place the caret at the end of the (single) edited line so the user
            // can start typing the new item immediately.
            if wasCaret {
                let nsResult = transformed as NSString
                let length = nsResult.hasSuffix("\n") ? nsResult.length - 1 : nsResult.length
                setSelectedRange(NSRange(location: linesRange.location + length, length: 0))
            }
        }
    }

    private func transformLineToggle(_ line: String) -> String {
        let ns = line as NSString
        let whole = NSRange(location: 0, length: ns.length)

        // Already a checklist: toggle its state.
        if let m = Self.checklistRegex.firstMatch(in: line, range: whole) {
            let stateRange = m.range(at: 3)
            let newState = ns.substring(with: stateRange).lowercased() == "x" ? " " : "x"
            let mutable = NSMutableString(string: line)
            mutable.replaceCharacters(in: stateRange, with: newState)
            return mutable as String
        }

        // Otherwise turn the line into a checklist item — including empty lines,
        // so you can start a fresh checklist with no text yet.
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
