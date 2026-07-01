import AppKit

/// A non-activating panel that can become key (so the text view accepts input)
/// and float above other apps, including full-screen ones.
final class NotesPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Owns the floating note panel: positioning under the notch, showing/hiding,
/// click-outside dismissal, and triggering a git backup on close.
final class PanelController: NSObject, NSWindowDelegate {

    private var panel: NotesPanel!
    private var editor: EditorViewController!
    private var globalClickMonitor: Any?

    /// Use the window's real on-screen state as the source of truth so a stuck
    /// flag can never make the status item appear unresponsive.
    var isVisible: Bool { panel?.isVisible ?? false }

    /// Set by the app delegate to open the Settings window.
    var onOpenSettings: (() -> Void)?

    private let panelSize = NSSize(width: 480, height: 380)

    override init() {
        super.init()
        buildPanel()
    }

    private func buildPanel() {
        // Borderless (no title bar) so padding can be uniform on all sides with
        // no dead drag zone over the text. The panel auto-positions on each open,
        // so a draggable title bar isn't needed.
        let panel = NotesPanel(
            contentRect: NSRect(origin: .zero, size: panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)

        panel.isMovableByWindowBackground = true

        // Float above normal windows and onto full-screen spaces.
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.delegate = self

        let editor = EditorViewController()
        panel.contentViewController = editor

        // Rounded corners for the borderless window.
        if let content = panel.contentView {
            content.wantsLayer = true
            content.layer?.cornerRadius = 12
            content.layer?.masksToBounds = true
        }

        self.panel = panel
        self.editor = editor
    }

    // MARK: - Positioning

    /// Center horizontally and pin just below the menu bar (and thus below the
    /// notch / built-in camera) so the user can read while looking at the lens.
    private func positionPanel() {
        guard let screen = NSScreen.main else { return }
        let size = panel.frame.size
        let gap: CGFloat = 6
        let x = screen.frame.midX - size.width / 2
        let topY = screen.visibleFrame.maxY - gap
        let y = topY - size.height
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    // MARK: - Show / hide

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        guard let repoURL = SettingsStore.shared.repoURL else { return }
        // Recover gracefully if the folder/notes file was removed externally.
        if !FileManager.default.fileExists(atPath: repoURL.appendingPathComponent("notes.md").path) {
            GitManager.shared.initializeRepo(at: repoURL) { [weak self] in
                self?.editor.loadNotes()
            }
        }

        editor.loadNotes()
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor.textView)
        startMonitoringOutsideClicks()
    }

    /// Idempotent — safe to call even if the panel is already hidden.
    func hide() {
        let wasVisible = panel.isVisible
        stopMonitoringOutsideClicks()

        editor.save()
        panel.orderOut(nil)

        if wasVisible, let url = SettingsStore.shared.repoURL {
            GitManager.shared.commitIfNeeded(in: url, message: commitMessage())
        }
    }

    private func commitMessage() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return "Standup notes — \(formatter.string(from: Date()))"
    }

    // MARK: - Click-outside dismissal

    private func startMonitoringOutsideClicks() {
        stopMonitoringOutsideClicks() // avoid stacking monitors on repeated shows
        // Global monitor only fires for events delivered to *other* apps, i.e.
        // clicks outside our panel — exactly the dismiss trigger we want.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
    }

    private func stopMonitoringOutsideClicks() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    // MARK: - NSWindowDelegate

    func windowDidResignKey(_ notification: Notification) {
        // Covers keyboard-driven focus changes (e.g. Cmd-Tab) the mouse monitor
        // won't catch.
        hide()
    }
}
