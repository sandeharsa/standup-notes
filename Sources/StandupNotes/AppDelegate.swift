import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var statusItem: NSStatusItem!
    private var panelController: PanelController!
    private var settingsWindowController: SettingsWindowController?
    private var onboardingWindowController: OnboardingWindowController?
    private var pushTimer: Timer?
    private var activityToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar utility: no Dock icon, no app switcher entry.
        NSApp.setActivationPolicy(.accessory)

        // Opt out of App Nap so the status item stays responsive after long
        // idle periods. This still allows the Mac to sleep normally.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .automaticTerminationDisabled],
            reason: "Keep the menu bar item responsive")

        SettingsStore.shared.applyTheme()
        SettingsStore.shared.onPushIntervalChange = { [weak self] in self?.schedulePush() }
        SettingsStore.shared.onHotKeyChange = { [weak self] in self?.registerHotKey() }

        setupMainMenu()
        setupStatusItem()

        panelController = PanelController()
        panelController.onOpenSettings = { [weak self] in self?.openSettings() }

        HotKeyManager.shared.onTrigger = { [weak self] in self?.hotKeyTriggered() }
        registerHotKey()

        NotificationCenter.default.addObserver(
            self, selector: #selector(repoChanged), name: .notesRepoChanged, object: nil)

        if SettingsStore.shared.hasCompletedOnboarding, SettingsStore.shared.repoURL != nil {
            schedulePush()
        } else {
            showOnboarding()
        }
    }

    // MARK: - Main menu

    /// An accessory app has no menu bar by default, which means the standard
    /// Cmd-A/C/V/X/Z key equivalents have nothing to fire them. The text view
    /// handles those directly; this menu mirrors them (and the formatting
    /// commands) for discoverability when the app is frontmost.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Standup Notes", action: #selector(quit), keyEquivalent: "q")
        appMenu.items.forEach { $0.target = self }
        appItem.submenu = appMenu

        // Edit menu (standard editing)
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redo)
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        // Format menu (Notes-style, expressed as markdown)
        let formatItem = NSMenuItem()
        mainMenu.addItem(formatItem)
        let formatMenu = NSMenu(title: "Format")
        func add(_ title: String, _ selector: Selector, _ key: String, _ mask: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: key)
            item.keyEquivalentModifierMask = mask
            formatMenu.addItem(item)
        }
        add("Bold", #selector(MarkdownTextView.formatBold(_:)), "b")
        add("Italic", #selector(MarkdownTextView.formatItalic(_:)), "i")
        add("Strikethrough", #selector(MarkdownTextView.formatStrikethrough(_:)), "x", [.command, .shift])
        formatMenu.addItem(.separator())
        add("Checklist", #selector(MarkdownTextView.formatChecklist(_:)), "l", [.command, .shift])
        add("Bulleted List", #selector(MarkdownTextView.formatBulletList(_:)), "7", [.command, .shift])
        formatMenu.addItem(.separator())
        add("Title", #selector(MarkdownTextView.formatTitle(_:)), "t", [.command, .shift])
        add("Heading", #selector(MarkdownTextView.formatHeading(_:)), "h", [.command, .shift])
        add("Subheading", #selector(MarkdownTextView.formatSubheading(_:)), "j", [.command, .shift])
        add("Body", #selector(MarkdownTextView.formatBody(_:)), "b", [.command, .shift])
        formatItem.submenu = formatMenu

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Global hot key

    private func registerHotKey() {
        HotKeyManager.shared.update(
            keyCode: SettingsStore.shared.hotKeyCode,
            modifiers: SettingsStore.shared.hotKeyModifiers)
    }

    private func hotKeyTriggered() {
        if SettingsStore.shared.hasCompletedOnboarding, SettingsStore.shared.repoURL != nil {
            panelController.toggle()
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
        if onboardingWindowController != nil {
            NSApp.activate(ignoringOtherApps: true)
            onboardingWindowController?.window?.makeKeyAndOrderFront(nil)
            return
        }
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
