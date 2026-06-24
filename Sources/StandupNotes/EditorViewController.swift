import AppKit

/// Hosts the scrollable markdown editor. Loads/saves the notes file and
/// debounces disk writes while typing. No chrome — the editor fills the panel.
final class EditorViewController: NSViewController, NSTextViewDelegate {

    private(set) var textView: MarkdownTextView!
    private var scrollView: NSScrollView!
    private var saveWorkItem: DispatchWorkItem?

    /// Top inset so the first line clears the (transparent, empty) title bar,
    /// which stays draggable for moving the window.
    private let topInset: CGFloat = 28

    override func loadView() {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 480, height: 360))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = .textBackgroundColor

        let tv = MarkdownTextView()
        let contentSize = scroll.contentSize
        tv.frame = NSRect(origin: .zero, size: contentSize)
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 10, height: topInset)
        tv.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = true

        tv.isRichText = true
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.font = .systemFont(ofSize: tv.baseFontSize)
        tv.backgroundColor = .textBackgroundColor
        tv.textColor = .textColor
        tv.insertionPointColor = .textColor
        tv.drawsBackground = true
        tv.typingAttributes = [
            .font: NSFont.systemFont(ofSize: tv.baseFontSize),
            .foregroundColor: NSColor.textColor
        ]
        tv.delegate = self
        // Accessing layoutManager opts into TextKit 1 so our glyph-hiding
        // delegate is consulted; this is how markdown markers are hidden.
        tv.layoutManager?.delegate = tv

        scroll.documentView = tv
        self.textView = tv
        self.scrollView = scroll
        self.view = scroll
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self, selector: #selector(repoChanged), name: .notesRepoChanged, object: nil)
        loadNotes()
    }

    @objc private func repoChanged() {
        loadNotes()
    }

    // MARK: - Persistence

    func loadNotes() {
        guard let url = SettingsStore.shared.notesFileURL else { return }
        let content = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        if textView.string != content {
            textView.string = content
        }
        textView.applyHighlighting()
    }

    func save() {
        saveWorkItem?.cancel()
        guard let url = SettingsStore.shared.notesFileURL else { return }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? textView.string.write(to: url, atomically: true, encoding: .utf8)
    }

    func textDidChange(_ notification: Notification) {
        saveWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
