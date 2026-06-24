import AppKit
import SwiftUI

/// Preferences window: notes folder, remote push interval, and theme.
final class SettingsWindowController: NSWindowController {

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false)
        window.title = "Standup Notes Settings"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let hosting = NSHostingController(rootView: SettingsView(
            onChangeFolder: { [weak self] in self?.changeFolder() }))
        window.contentViewController = hosting
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func changeFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose a folder for your standup notes. A git repository will be created here if one doesn't exist yet."

        guard panel.runModal() == .OK, let url = panel.url else { return }
        SettingsStore.shared.setRepo(to: url)
    }
}

private struct SettingsView: View {
    @ObservedObject private var settings = SettingsStore.shared
    let onChangeFolder: () -> Void

    @State private var hasRemote = false

    var body: some View {
        Form {
            Section("Notes Repository") {
                LabeledContent("Folder") {
                    Text(displayPath)
                        .truncationMode(.middle)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Button("Change Folder…", action: onChangeFolder)
                    Button("Reveal in Finder") {
                        if let url = settings.repoURL { NSWorkspace.shared.open(url) }
                    }
                    .disabled(settings.repoURL == nil)
                }
                Text("Notes are committed when you close the window, at most once every 12 hours.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sync") {
                Picker("Push to remote", selection: $settings.pushIntervalMinutes) {
                    Text("Never").tag(0)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every hour").tag(60)
                    Text("Every 4 hours").tag(240)
                    Text("Once a day").tag(1440)
                }
                Text(hasRemote
                     ? "A remote named “origin” is configured — changes will be pushed on this schedule."
                     : "No “origin” remote found. Add one with `git remote add origin <url>` in the notes folder to enable pushing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Appearance") {
                Picker("Theme", selection: $settings.theme) {
                    ForEach(SettingsStore.Theme.allCases) { theme in
                        Text(theme.label).tag(theme)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 420)
        .onAppear(perform: refreshRemoteStatus)
        .onChange(of: settings.repoPath) { _ in refreshRemoteStatus() }
    }

    private var displayPath: String {
        let path = settings.repoPath
        if path.isEmpty { return "Not set" }
        return (path as NSString).abbreviatingWithTildeInPath
    }

    private func refreshRemoteStatus() {
        guard let url = settings.repoURL else { hasRemote = false; return }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = GitManager.shared.hasRemoteOrigin(url)
            DispatchQueue.main.async { hasRemote = result }
        }
    }
}
