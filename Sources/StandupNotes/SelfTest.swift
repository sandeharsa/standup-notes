import AppKit

/// Headless smoke test + offscreen renderer, run via `STANDUP_SELFTEST=1`.
/// Exercises the glyph-hiding pipeline and click-to-toggle, and (when
/// `STANDUP_SELFTEST_OUT` is set) renders the editor to a PNG for visual review.
enum SelfTest {
    static func run() {
        let width: CGFloat = 480
        let height: CGFloat = 540
        let padding: CGFloat = 22

        let tv = MarkdownTextView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        tv.isVerticallyResizable = true
        tv.textContainerInset = NSSize(width: padding, height: padding)
        tv.textContainer?.containerSize = NSSize(width: width - padding * 2, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true
        tv.font = .systemFont(ofSize: tv.baseFontSize)
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .textColor
        tv.appearance = NSAppearance(named: .darkAqua)
        tv.layoutManager?.delegate = tv

        tv.string = """
        # Friday
        - [ ] Usual meetings
        - [x] Verify admin tool usage for better-auth users
        - [ ] Make _Id be computed on initial state setup

        # Monday
        - [ ] PR changes testing (thanks McLean for the long review note that wraps onto a second line here)
        - a plain bullet item
        """
        tv.applyHighlighting()

        guard let lm = tv.layoutManager, let tc = tv.textContainer else {
            FileHandle.standardError.write(Data("SELFTEST FAIL: no layout manager\n".utf8))
            exit(1)
        }
        lm.ensureLayout(for: tc)
        let glyphs = lm.numberOfGlyphs

        // Verify click-to-toggle flips the backing markdown.
        let before = tv.string
        guard let center = tv.firstCheckboxCenterForTesting() else {
            FileHandle.standardError.write(Data("SELFTEST FAIL: no checkbox found\n".utf8))
            exit(1)
        }
        let toggled = tv.simulateClickForTesting(at: center)
        let changed = tv.string != before
        if !toggled || !changed {
            FileHandle.standardError.write(Data("SELFTEST FAIL: checkbox click did not toggle\n".utf8))
            exit(1)
        }
        // Restore so the rendered image shows the original states.
        tv.string = before
        tv.applyHighlighting()
        lm.ensureLayout(for: tc)

        if let outPath = ProcessInfo.processInfo.environment["STANDUP_SELFTEST_OUT"] {
            renderPNG(tv: tv, to: outPath)
        }

        print("SELFTEST OK glyphs=\(glyphs) click[toggled=\(toggled) changed=\(changed)]")
    }

    private static func renderPNG(tv: NSView, to path: String) {
        let appearance = NSAppearance(named: .darkAqua)!
        appearance.performAsCurrentDrawingAppearance {
            guard let rep = tv.bitmapImageRepForCachingDisplay(in: tv.bounds) else { return }
            tv.cacheDisplay(in: tv.bounds, to: rep)
            guard let data = rep.representation(using: .png, properties: [:]) else { return }
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
