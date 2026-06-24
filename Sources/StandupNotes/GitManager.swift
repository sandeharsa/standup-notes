import Foundation

/// Wraps the `git` CLI for backing up notes. All work runs on a private serial
/// queue so the UI never blocks on git I/O.
final class GitManager {
    static let shared = GitManager()

    private let queue = DispatchQueue(label: "com.standupnotes.git")

    /// Commits are debounced so they happen at most this often.
    private let commitDebounce: TimeInterval = 12 * 60 * 60 // 12 hours

    private let gitPath = "/usr/bin/git"

    // MARK: - Process helper

    @discardableResult
    private func run(_ args: [String], in dir: URL) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: gitPath)
        process.arguments = args
        process.currentDirectoryURL = dir

        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0" // never block waiting for credentials
        process.environment = env

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return (-1, "\(error)")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }

    // MARK: - Queries

    func isGitRepo(_ dir: URL) -> Bool {
        FileManager.default.fileExists(atPath: dir.appendingPathComponent(".git").path)
    }

    func lastCommitDate(_ dir: URL) -> Date? {
        let (status, output) = run(["log", "-1", "--format=%ct"], in: dir)
        guard status == 0 else { return nil }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let seconds = TimeInterval(trimmed) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    func hasRemoteOrigin(_ dir: URL) -> Bool {
        guard isGitRepo(dir) else { return false }
        let (status, output) = run(["remote"], in: dir)
        guard status == 0 else { return false }
        return output.split(whereSeparator: \.isNewline).contains("origin")
    }

    private func hasChanges(_ dir: URL) -> Bool {
        let (_, output) = run(["status", "--porcelain"], in: dir)
        return !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func currentBranch(_ dir: URL) -> String {
        let (_, output) = run(["rev-parse", "--abbrev-ref", "HEAD"], in: dir)
        let branch = output.trimmingCharacters(in: .whitespacesAndNewlines)
        return branch.isEmpty ? "main" : branch
    }

    private func configureIdentityIfNeeded(_ dir: URL) {
        let (nameStatus, name) = run(["config", "user.name"], in: dir)
        if nameStatus != 0 || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            run(["config", "user.name", "Standup Notes"], in: dir)
        }
        let (emailStatus, email) = run(["config", "user.email"], in: dir)
        if emailStatus != 0 || email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            run(["config", "user.email", "standup-notes@localhost"], in: dir)
        }
    }

    // MARK: - Mutations

    /// Ensure the folder exists, is a git repo, contains a notes file, and has at
    /// least one commit. Safe to call repeatedly.
    func initializeRepo(at dir: URL, completion: (() -> Void)? = nil) {
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)

            if !self.isGitRepo(dir) {
                self.run(["init"], in: dir)
                // Prefer "main" as the default branch name regardless of git config.
                self.run(["symbolic-ref", "HEAD", "refs/heads/main"], in: dir)
            }

            let notes = dir.appendingPathComponent("notes.md")
            if !fm.fileExists(atPath: notes.path) {
                let template = """
                # Standup Notes

                ## Yesterday
                - [ ] \n
                ## Today
                - [ ] \n
                ## Blockers
                - [ ] \n
                """
                try? template.write(to: notes, atomically: true, encoding: .utf8)
            }

            if self.lastCommitDate(dir) == nil {
                self.configureIdentityIfNeeded(dir)
                self.run(["add", "-A"], in: dir)
                self.run(["commit", "-m", "Initial commit"], in: dir)
            }

            DispatchQueue.main.async { completion?() }
        }
    }

    /// Commit pending changes, but only if at least `commitDebounce` has elapsed
    /// since the last commit. The on-disk notes file is always current; this only
    /// throttles how often we snapshot into git history.
    func commitIfNeeded(in dir: URL, message: String) {
        queue.async {
            guard self.isGitRepo(dir), self.hasChanges(dir) else { return }
            if let last = self.lastCommitDate(dir),
               Date().timeIntervalSince(last) < self.commitDebounce {
                return // within the 12h debounce window
            }
            self.configureIdentityIfNeeded(dir)
            self.run(["add", "-A"], in: dir)
            self.run(["commit", "-m", message], in: dir)
        }
    }

    /// Push to `origin` if a remote is configured. No-op otherwise.
    func push(in dir: URL) {
        queue.async {
            guard self.hasRemoteOrigin(dir) else { return }
            let branch = self.currentBranch(dir)
            self.run(["push", "origin", branch], in: dir)
        }
    }
}
