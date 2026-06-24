import AppKit
import Combine

extension Notification.Name {
    /// Posted when the notes repository location changes.
    static let notesRepoChanged = Notification.Name("standupnotes.notesRepoChanged")
}

/// Single source of truth for user preferences, persisted in UserDefaults.
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let repoPath = "notesRepoPath"
        static let pushIntervalMinutes = "pushIntervalMinutes"
        static let theme = "theme"
        static let onboarded = "hasCompletedOnboarding"
        static let hotKeyCode = "hotKeyCode"
        static let hotKeyModifiers = "hotKeyModifiers"
    }

    /// Default open shortcut: Control-Option-Command-N (N == virtual key code 45).
    static let defaultHotKeyCode = 45
    static let defaultHotKeyModifiers: NSEvent.ModifierFlags = [.control, .option, .command]

    enum Theme: String, CaseIterable, Identifiable, Hashable {
        case system, light, dark
        var id: String { rawValue }
        var label: String {
            switch self {
            case .system: return "System"
            case .light: return "Light"
            case .dark: return "Dark"
            }
        }
    }

    /// Called when the push interval changes so the app can reschedule its timer.
    var onPushIntervalChange: (() -> Void)?

    /// Called when the open-window hot key changes so the app can re-register it.
    var onHotKeyChange: (() -> Void)?

    @Published var repoPath: String {
        didSet { defaults.set(repoPath, forKey: Keys.repoPath) }
    }

    @Published var pushIntervalMinutes: Int {
        didSet {
            defaults.set(pushIntervalMinutes, forKey: Keys.pushIntervalMinutes)
            onPushIntervalChange?()
        }
    }

    @Published var theme: Theme {
        didSet {
            defaults.set(theme.rawValue, forKey: Keys.theme)
            applyTheme()
        }
    }

    @Published var hotKeyCode: Int {
        didSet { defaults.set(hotKeyCode, forKey: Keys.hotKeyCode) }
    }

    @Published var hotKeyModifiersRaw: Int {
        didSet { defaults.set(hotKeyModifiersRaw, forKey: Keys.hotKeyModifiers) }
    }

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Keys.onboarded) }
        set { defaults.set(newValue, forKey: Keys.onboarded) }
    }

    private init() {
        repoPath = defaults.string(forKey: Keys.repoPath) ?? ""
        pushIntervalMinutes = defaults.object(forKey: Keys.pushIntervalMinutes) as? Int ?? 0
        theme = Theme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
        hotKeyCode = defaults.object(forKey: Keys.hotKeyCode) as? Int ?? Self.defaultHotKeyCode
        hotKeyModifiersRaw = defaults.object(forKey: Keys.hotKeyModifiers) as? Int
            ?? Int(Self.defaultHotKeyModifiers.rawValue)
    }

    // MARK: - Open-window hot key

    var hotKeyModifiers: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(hotKeyModifiersRaw))
    }

    /// Update both parts of the shortcut and notify once.
    func setHotKey(keyCode: Int, modifiers: NSEvent.ModifierFlags) {
        hotKeyCode = keyCode
        hotKeyModifiersRaw = Int(modifiers.rawValue)
        onHotKeyChange?()
    }

    func resetHotKeyToDefault() {
        setHotKey(keyCode: Self.defaultHotKeyCode, modifiers: Self.defaultHotKeyModifiers)
    }

    /// Human-readable shortcut, e.g. "⌃⌥⌘N".
    var hotKeyDisplayString: String {
        let mods = hotKeyModifiers
        var result = ""
        if mods.contains(.control) { result += "⌃" }
        if mods.contains(.option) { result += "⌥" }
        if mods.contains(.shift) { result += "⇧" }
        if mods.contains(.command) { result += "⌘" }
        result += Self.keyName(for: hotKeyCode)
        return result.isEmpty ? "None" : result
    }

    /// Maps a virtual key code to a display label (US layout) for common keys.
    static func keyName(for keyCode: Int) -> String {
        let map: [Int: String] = [
            0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C",
            9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
            18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9",
            26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[",
            34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\",
            43: ",", 44: "/", 45: "N", 46: "M", 47: ".", 50: "`",
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋",
            123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6"
        ]
        return map[keyCode] ?? "Key \(keyCode)"
    }

    // MARK: - Derived locations

    var repoURL: URL? {
        repoPath.isEmpty ? nil : URL(fileURLWithPath: repoPath)
    }

    var notesFileURL: URL? {
        repoURL?.appendingPathComponent("notes.md")
    }

    /// Default location used when the user opts out of choosing a custom folder.
    static var defaultRepoURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return docs.appendingPathComponent("Standup Notes", isDirectory: true)
    }

    // MARK: - Mutations

    /// Point the app at a new repository folder, migrating existing notes if the
    /// destination doesn't already have a notes file, then (re)initialize git.
    func setRepo(to newURL: URL) {
        let newNotesURL = newURL.appendingPathComponent("notes.md")
        let fm = FileManager.default

        if !fm.fileExists(atPath: newNotesURL.path),
           let oldURL = notesFileURL, fm.fileExists(atPath: oldURL.path) {
            try? fm.createDirectory(at: newURL, withIntermediateDirectories: true)
            try? fm.copyItem(at: oldURL, to: newNotesURL)
        }

        repoPath = newURL.path
        GitManager.shared.initializeRepo(at: newURL)
        NotificationCenter.default.post(name: .notesRepoChanged, object: nil)
    }

    func applyTheme() {
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
