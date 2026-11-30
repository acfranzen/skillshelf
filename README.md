# SkillShelf

A small Mac app for finding, reading, and syncing your AI agent skills (`SKILL.md`) across Claude Code, Codex, Cursor, Antigravity, Gemini, Grok, and your code folders.

It lives in your top menu bar, stays out of your way, and keeps one shared copy of your skills in `~/.agents/skills/` so you don't end up with different versions scattered across every AI app.

<p align="center">
  <img src="docs/screenshots/hero-window.png" alt="SkillShelf full library window showing apps, packs, and skills" width="880" />
</p>

## Install

```bash
brew install --cask --no-quarantine acfranzen/tap/skillshelf
```

This installs `SkillShelf.app` into `/Applications` and adds the `skillshelf` command to your terminal.

Prefer a manual download? Grab the `.zip` from [Releases](https://github.com/acfranzen/skillshelf/releases), unzip it, and drag `SkillShelf.app` into `/Applications`.

## What it does

### Menu bar search & Quick Look
Click the SkillShelf icon in your top menu bar to search every skill on your Mac. Press `Space` (or click a skill) to read its `SKILL.md` right there, copy the prompt, or flip it on/off in each app. Click the pin icon if you want the small window to stay floating while you work, or click **Window** (`⌘⇧L`) to open the full app.

<p align="center">
  <img src="docs/screenshots/menubar-quicklook.png" alt="SkillShelf menu bar search and Quick Look" width="840" />
</p>

### Quick search from anywhere (`⌘⇧S`)
Hit `⌘⇧S` in any app to pop open a Spotlight-style search bar. Jump to a skill, toggle it on or off (`⌘T`), copy its prompt (`⌘C`), or show its folder in Finder (`⌘O`).

<p align="center">
  <img src="docs/screenshots/spotlight-launcher.png" alt="SkillShelf quick search bar" width="760" />
</p>

### Clean skill reader & sync (`⌘⇧L`)
Open the full window to browse everything as cards (`⌘1`), a list (`⌘2`), or an app-by-app grid (`⌘3`). Group skills into sets to sync them across apps at once, export `.zip` bundles for web/cloud AI tools, or fix broken links and out-of-sync copies in **Flagged** (`⌘4`). Click any skill to read its instructions cleanly or view the raw `SKILL.md`.

<p align="center">
  <img src="docs/screenshots/skill-inspector.png" alt="SkillShelf skill details and instructions" width="840" />
</p>

### Useful alerts only
SkillShelf watches your folders in the background and only sends a Mac notification when a new skill shows up on disk or two copies of a skill fall out of sync. Click the notification to jump straight to it.

Rescans keep your current results visible. Skill switches show when a change is pending, and sync reports its current phase so you can keep browsing while it runs.

## Terminal commands

```bash
skillshelf scan [--json]
skillshelf list [--json]
skillshelf issues [--json]
skillshelf toggle <skill> <app|all> <on|off>
skillshelf sync [--set <name>] [--harness <apps>] [--skills <names>] [--mirror]
skillshelf export [skill] [--set <name>] [--copy]
skillshelf set list|save|delete
skillshelf version list|publish|restore|diff <slug> [--note "..."]
skillshelf watch-folders [list|add <dir>|remove <dir>]
```

## Build it yourself

Needs macOS 26+ and Xcode.

```bash
swift test
./Scripts/package_app.sh --install
open /Applications/SkillShelf.app
```

For release comparisons, run the [manual performance suite](docs/performance-suite.md).
