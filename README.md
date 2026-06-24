# Standup Notes

A tiny macOS menu bar app for jotting daily stand-up notes. It lives in the
status bar (no Dock icon), drops a small markdown editor just below the
notch/camera so you can read your notes while looking at the lens on a video
call, and backs everything up to a local git repository.

> "Standup Notes" is a placeholder name.

## Features

- **Menu bar only** — status bar icon, no Dock icon, no app-switcher entry
  (`LSUIElement` + `.accessory` activation policy).
- **Notch-aligned panel** — clicking the status icon opens a small window in the
  top center of the screen, just below the menu bar (and the built-in camera).
- **Floats over full-screen apps** — appears on top of full-screen Zoom/Slack/etc.
  via a non-activating panel with `.canJoinAllSpaces` + `.fullScreenAuxiliary`.
- **Rendered markdown editor** — markdown is rendered in place: heading `#`s and
  inline `**`/`` ` `` markers are hidden, and `- [ ]` / `- [x]` checklists and
  bullets are drawn as real checkbox/bullet symbols in a left gutter. The
  underlying text storage stays raw markdown, so **saving and copying yield full
  markdown** — the rendering is presentation-only (glyph hiding + gutter drawing).
  - Click a checkbox to toggle it.
  - `⇧⌘L` turns the current line(s) into a checklist — including an empty line,
    so you can start a fresh list with no text yet.
  - Press Return on a list item to continue the list (empty item ends it).
  - Apple Notes–style editing shortcuts (see below).
- **Global open shortcut** — a configurable system-wide hot key opens the window
  from any app. Default: `⌃⌥⌘N`. Change it in Settings.
- **Scrollable** — long notes scroll within the window.
- **Click-away to close** — clicking outside the window hides it but keeps the
  status bar icon.
- **Git backup on close** — debounced so commits land at most once every 12
  hours. The notes file on disk is always saved immediately; git just snapshots.
- **Choose your repo** — on first launch, pick a default location (the app
  creates the repo) or a custom git folder. Changeable later in Settings.
- **Scheduled remote push** — set an interval in Settings to `git push` to
  `origin` (only if a remote is configured).
- **Light / Dark / System** theme.

## Keyboard shortcuts

In the notes editor:

| Shortcut | Action |
|---|---|
| `⌘A` / `⌘C` / `⌘V` / `⌘X` | Select all / copy / paste / cut |
| `⌘Z` / `⇧⌘Z` | Undo / redo |
| `⌘B` | Bold (`**…**`) |
| `⌘I` | Italic (`*…*`) |
| `⇧⌘X` | Strikethrough (`~~…~~`) |
| `⇧⌘L` | Toggle checklist on the current line(s) |
| `⇧⌘7` | Bulleted list |
| `⇧⌘T` / `⇧⌘H` / `⇧⌘J` | Title / Heading / Subheading (`#`, `##`, `###`) |
| `⇧⌘B` | Body — clear the line's block style |

These commands are also in the Edit and Format menus (visible when the app is
frontmost). Formatting is expressed as plain markdown so the notes file stays
clean and diffable in git.

Global (works from any app): `⌃⌥⌘N` (configurable) opens/closes the notes window.

## Requirements

- macOS 13+
- Xcode / Swift toolchain (Swift 6, ships with Xcode 15+)
- `git` on `PATH` (`/usr/bin/git`)

## Build & run

```sh
make run      # release build, bundle into StandupNotes.app, and launch
make app      # build the .app bundle without launching
make debug    # faster debug build of the bundle
make clean
```

The build compiles a SwiftPM executable (`swift build`) and wraps it in
`StandupNotes.app` with an `Info.plist` that marks it as a menu bar agent. The
bundle is ad-hoc code-signed so macOS grants it a stable identity.

To launch at login, add `StandupNotes.app` under
System Settings → General → Login Items.

## How notes are stored

Notes live in a single `notes.md` file inside the git repository you choose. The
app writes to disk as you type (debounced ~0.5s) and commits on window close, no
more often than every 12 hours. To enable remote backup:

```sh
cd "<your notes folder>"
git remote add origin <url>
```

…then pick a push interval in Settings.

## Project layout

```
Package.swift                     SwiftPM manifest (macOS executable)
Resources/Info.plist              Bundle metadata (LSUIElement, etc.)
Makefile                          Build + bundle + sign + run
Sources/StandupNotes/
  main.swift                      App bootstrap
  AppDelegate.swift               Status bar item, menu, push timer
  PanelController.swift           Floating panel: position, overlay, dismissal
  EditorViewController.swift      Scrollable editor + header
  MarkdownTextView.swift          Highlighting, checkboxes, list continuation
  SettingsStore.swift             Preferences (UserDefaults)
  GitManager.swift                git CLI wrapper (commit debounce, push)
  OnboardingWindowController.swift First-run location picker
  SettingsWindowController.swift  Settings UI
```
