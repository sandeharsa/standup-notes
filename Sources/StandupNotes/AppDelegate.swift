import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var panelController: PanelController!
    private var settingsWindowController: SettingsWindowController?
    private var onboardingWindowController: OnboardingWindowController?
    private var pushTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar utility: no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)

        SettingsStore.shared.applyTheme()
        SettingsStore.shared.onPushIntervalChange = { [weak self] in self?.schedulePush() }

        setupStatusItem()

        panelController = PanelController()
        panelController.onOpenSettings = { [weak self] in self?.openSettings() }

        NotificationCenter.default.addObserver(
            self, selector: #selector(repoChanged), name: .notesRepoChanged, object: nil)

        if SettingsStore.shared.hasCompletedOnboarding, SettingsStore.shared.repoURL != nil {
            schedulePush()
        } else {
            showOnboarding()
        }
    }

    // MARK: - Status bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "checklist", accessibilityDescription: "Standup Notes")
            image?.isTemplate = true
            button.image = image
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        let event = NSApp.currentEvent
        let isRightClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)

        if isRightClick {
            showContextMenu()
        } else {
            panelController.toggle()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Notes", action: #selector(openNotes), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(withTitle: "Reveal Notes Folder in Finder", action: #selector(openNotesFolder), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Standup Notes", action: #selector(quit), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }

        if let button = statusItem.button {
            let location = NSPoint(x: 0, y: button.bounds.height + 4)
            menu.popUp(positioning: nil, at: location, in: button)
        }
    }

    @objc private func openNotes() { panelController.show() }

    @objc private func openNotesFolder() {
        guard let url = SettingsStore.shared.repoURL else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: - Settings & onboarding windows

    @objc private func openSettings() {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController()
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindowController?.showWindow(nil)
        settingsWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    private func showOnboarding() {
        onboardingWindowController = OnboardingWindowController { [weak self] in
            self?.onboardingWindowController = nil
            self?.schedulePush()
            self?.panelController.show()
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindowController?.showWindow(nil)
        onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Remote push timer

    @objc private func repoChanged() { schedulePush() }

    private func schedulePush() {
        pushTimer?.invalidate()
        pushTimer = nil

        let minutes = SettingsStore.shared.pushIntervalMinutes
        guard minutes > 0, let url = SettingsStore.shared.repoURL else { return }

        let interval = TimeInterval(minutes * 60)
        let timer = Timer(timeInterval: interval, repeats: true) { _ in
            GitManager.shared.push(in: url)
        }
        RunLoop.main.add(timer, forMode: .common)
        pushTimer = timer
    }
}
