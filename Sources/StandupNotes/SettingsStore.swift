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
    }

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

    var hasCompletedOnboarding: Bool {
        get { defaults.bool(forKey: Keys.onboarded) }
        set { defaults.set(newValue, forKey: Keys.onboarded) }
    }

    private init() {
        repoPath = defaults.string(forKey: Keys.repoPath) ?? ""
        pushIntervalMinutes = defaults.object(forKey: Keys.pushIntervalMinutes) as? Int ?? 0
        theme = Theme(rawValue: defaults.string(forKey: Keys.theme) ?? "") ?? .system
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
