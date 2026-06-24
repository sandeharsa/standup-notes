import AppKit
import SwiftUI

/// First-run window: pick a default location (app creates the repo) or a custom
/// git repo folder.
final class OnboardingWindowController: NSWindowController {

    private let onComplete: () -> Void

    init(onComplete: @escaping () -> Void) {
        self.onComplete = onComplete

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 380),
            styleMask: [.titled],
            backing: .buffered,
            defer: false)
        window.title = "Welcome to Standup Notes"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let hosting = NSHostingController(rootView: OnboardingView(
            onUseDefault: { [weak self] in self?.useDefault() },
            onChooseCustom: { [weak self] in self?.chooseCustom() }))
        window.contentViewController = hosting
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func useDefault() {
        let url = SettingsStore.defaultRepoURL
        SettingsStore.shared.repoPath = url.path
        GitManager.shared.initializeRepo(at: url) { [weak self] in
            self?.finish()
        }
    }

    private func chooseCustom() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose a folder for your standup notes. A git repository will be created here if one doesn't exist yet."

        guard panel.runModal() == .OK, let url = panel.url else { return }
        SettingsStore.shared.repoPath = url.path
        GitManager.shared.initializeRepo(at: url) { [weak self] in
            self?.finish()
        }
    }

    private func finish() {
        SettingsStore.shared.hasCompletedOnboarding = true
        window?.close()
        onComplete()
    }
}

private struct OnboardingView: View {
    let onUseDefault: () -> Void
    let onChooseCustom: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "checklist")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
                .padding(.top, 28)

            Text("Standup Notes")
                .font(.title2).bold()

            Text("Your notes are stored as a markdown file inside a git repository so every day is backed up. Where should they live?")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 28)

            VStack(spacing: 10) {
                Button(action: onUseDefault) {
                    VStack(spacing: 2) {
                        Text("Use Default Location").bold()
                        Text("Creates a repo in Documents/Standup Notes")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)

                Button(action: onChooseCustom) {
                    VStack(spacing: 2) {
                        Text("Choose Custom Folder…").bold()
                        Text("Use your own git repository")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }
                .controlSize(.large)
            }
            .padding(.horizontal, 28)

            Spacer(minLength: 12)
        }
        .frame(width: 460, height: 380)
    }
}
