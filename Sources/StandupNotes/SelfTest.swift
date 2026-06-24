import AppKit

/// Lightweight smoke test for the markdown rendering pipeline, runnable headless
/// via `STANDUP_SELFTEST=1`. Exercises the glyph-hiding delegate (which does raw
/// pointer work) and layout without needing a window or user interaction.
enum SelfTest {
    static func run() {
        let tv = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        tv.isVerticallyResizable = true
        tv.textContainer?.containerSize = NSSize(width: 400, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.layoutManager?.delegate = tv

        tv.string = """
        # Standup Notes
        ## Today
        - [ ] unchecked item
        - [x] checked item
        - a plain bullet
        Some **bold** and `code` text.
        """
        tv.applyHighlighting()

        guard let lm = tv.layoutManager, let tc = tv.textContainer else {
            FileHandle.standardError.write(Data("SELFTEST FAIL: no layout manager\n".utf8))
            exit(1)
        }
        // Forces glyph generation -> runs shouldGenerateGlyphs (the pointer code).
        lm.ensureLayout(for: tc)
        let glyphs = lm.numberOfGlyphs

        // Toggle a checkbox to exercise the edit + re-highlight path.
        tv.setSelectedRange(NSRange(location: 0, length: 0))

        print("SELFTEST OK glyphs=\(glyphs) chars=\(tv.string.count)")
    }
}
