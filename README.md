# SkillShelf for macOS

A native macOS 26 menu bar app, Spotlight launcher, and CLI for managing, syncing, and quick-looking AI agent skills (`SKILL.md`) across Claude Code, Codex, Cursor, Antigravity, Gemini, Grok, and workspace repos.

Built with **Swift 6, AppKit (`NSGlassEffectView` / `NSPanel`), SwiftUI (`NavigationSplitView`), and kernel `FSEvents`**. Stores shared skill state in `~/.skillemetry/shelf/` and `~/.agents/skills/` so it works seamlessly with [Skillemetry](https://skillemetry.com).

<p align="center">
  <img src="docs/screenshots/menubar-quicklook.png" alt="SkillShelf Menu Bar Search and Expandable Quick Look" width="840" />
</p>

## Install

### Homebrew (Recommended)

```bash
brew install --cask acfranzen/tap/skillshelf
```

*(Until Apple Developer ID notarization is added, pass `--no-quarantine` if Gatekeeper prompts on first launch: `brew install --cask --no-quarantine acfranzen/tap/skillshelf`.)*

Installing the cask places `SkillShelf.app` in `/Applications` and links the `skillshelf` CLI into your `PATH`.

### GitHub Releases

Download `SkillShelf-v*.zip` from [Releases](https://github.com/acfranzen/skillshelf/releases), unzip, and drag `SkillShelf.app` into `/Applications`.

## What It Does

### 1. Menu Bar Search + Expandable Quick Look
- Lives quietly in the top menu bar (`LSUIElement`, no Dock icon when closed) showing only the SkillShelf icon.
- Click the topbar icon for a compact search popover with `↑`/`↓` keyboard navigation, `Space`/click side-pane Quick Look (`SKILL.md` preview/raw reader, `Copy Prompt`, `Reveal`, harness toggles), `Pin` (`📌`) floating mode, and a collapsible `Flagged & Recent` feed.
- Click **Window** (`⌘⇧L`) anytime to open the full Library window (visible in Dock/`⌘Tab` while open, returns to topbar-only on close).

### 2. Global `⌘⇧S` Spotlight Launcher
- Center-screen floating search bar (Carbon hotkey, zero Accessibility prompts) with fuzzy search, `⌘T` master toggle, `⌘C` copy prompt, and `⌘O` reveal in Finder.

<p align="center">
  <img src="docs/screenshots/spotlight-launcher.png" alt="SkillShelf Global Spotlight Launcher" width="760" />
</p>

### 3. Library Window (`⌘⇧L`) & Multi-Harness Sync
- Browse Plugin Packs and standalone skills across Cards (`⌘1`), List (`⌘2`), Harness Matrix (`⌘3`), and Flagged Triage (`⌘4`) with side-by-side drift diffs.
- Consolidate skills into `~/.agents/skills` via Skill Sets, toggle harnesses individually or globally, and export `.zip` / `.py` bundles for cloud harnesses.

<p align="center">
  <img src="docs/screenshots/library-cards.png" alt="SkillShelf Library Cards Gallery" width="840" />
</p>

### 4. Two-Column Skill Inspector
- Inspect rendered or raw `SKILL.md` instructions alongside Universal (`~/.agents/skills`) and dedicated harness switches, with 1-click Reveal, Open, and Skillemetry handoff.

<p align="center">
  <img src="docs/screenshots/skill-inspector.png" alt="SkillShelf Two-Column Skill Inspector" width="840" />
</p>

### 5. Native macOS Notifications
- Clickable macOS Notification Center alerts (`UNUserNotificationCenter`, respects Focus) for newly discovered skills (click → Quick Look) and new drift or broken symlinks (click → Flagged Triage).

## Companion CLI

```bash
skillshelf scan [--json]
skillshelf list [--json]
skillshelf probe <path> [--json]
skillshelf issues [--json]
skillshelf toggle <skill> <harness|all> <on|off>
skillshelf sync [--set <id>] [--harness <k1,k2>] [--skills <s1,s2>] [--mirror]
skillshelf export [id-or-name] [--set <id>] [--pack <id>] [--harness <key>] [--copy] [--json]
skillshelf set list|save|delete
skillshelf watch-folders [list|add <dir>|remove <dir>]
```

## Build from Source

Requires macOS 26+ and Xcode / Swift 6.2+.

```bash
# Run unit & integration tests
swift test

# Build, package, and install /Applications/SkillShelf.app
./Scripts/package_app.sh --install

# Launch quietly in the top menu bar
open /Applications/SkillShelf.app

# Build a release zip and print its SHA-256
./Scripts/release.sh
```
