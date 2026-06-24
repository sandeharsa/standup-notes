import AppKit

/// Hosts the scrollable markdown editor and a slim header with a settings gear.
/// Loads/saves the notes file and debounces disk writes while typing.
final class EditorViewController: NSViewController, NSTextViewDelegate {

    private(set) var textView: MarkdownTextView!
    private var scrollView: NSScrollView!
    private var saveWorkItem: DispatchWorkItem?

    /// Invoked when the user clicks the gear in the header.
    var onSettingsRequested: (() -> Void)?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 360))

        // --- Header -------------------------------------------------------
        let header = NSView()
        header.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "Standup Notes")
        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.textColor = .secondaryLabelColor
        title.translatesAutoresizingMaskIntoConstraints = false

        let gear = NSButton()
        gear.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        gear.isBordered = false
        gear.bezelStyle = .regularSquare
        gear.imageScaling = .scaleProportionallyDown
        gear.contentTintColor = .secondaryLabelColor
        gear.target = self
        gear.action = #selector(settingsClicked)
        gear.translatesAutoresizingMaskIntoConstraints = false

        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false

        header.addSubview(title)
        header.addSubview(gear)
        header.addSubview(separator)

        // --- Editor -------------------------------------------------------
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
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
        tv.textContainerInset = NSSize(width: 8, height: 10)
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

        scroll.documentView = tv
        self.textView = tv
        self.scrollView = scroll

        container.addSubview(header)
        container.addSubview(scroll)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: container.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 30),

            title.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 12),
            title.centerYAnchor.constraint(equalTo: header.centerYAnchor),

            gear.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            gear.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            gear.widthAnchor.constraint(equalToConstant: 22),
            gear.heightAnchor.constraint(equalToConstant: 22),

            separator.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: header.bottomAnchor),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(
            self, selector: #selector(repoChanged), name: .notesRepoChanged, object: nil)
        loadNotes()
    }

    @objc private func settingsClicked() {
        onSettingsRequested?()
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
