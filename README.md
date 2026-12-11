# SkillShelf

A small Mac app for finding, reading, updating, and syncing your AI agent skills (`SKILL.md`) across Claude Code, Codex, Cursor, Antigravity, Gemini, Grok, Muse, cloud harnesses (Grok Bot, Claude Duet, Dot), and your code folders.

It lives in your top menu bar, stays out of your way, keeps one shared copy of your skills in `~/.agents/skills/` so you don't end up with different versions scattered across every AI app, syncs versioned skills and team packs through **SkillVault** (`vault.skillemetry.ai`), and keeps GitHub and `skills.sh` skills up to date with 1-click diffs and updates.

<p align="center">
  <img src="docs/screenshots/hero-window.png" alt="SkillShelf full library window showing harnesses, plugin packs, and GitHub-tracked skills" width="880" />
</p>

## Install

Requires **macOS 26 (Apple Silicon)**.

```bash
brew install --cask acfranzen/tap/skillshelf
```

This installs signed, Apple-notarized `SkillShelf.app` into `/Applications` and adds the `skillshelf` command to your terminal.

Prefer a manual download? Grab the latest `.zip` from [Releases](https://github.com/acfranzen/skillshelf/releases/latest), unzip it, and drag `SkillShelf.app` into `/Applications`.

## Update

Open SkillShelf’s menu bar icon and click **Update to…** when a new release is available — SkillShelf installs the update and reopens automatically. Right-click the menu bar icon and choose **Check for Updates…** to check immediately. Homebrew copies upgrade through your tap, and ZIP copies use Sparkle to verify the signed release.

## What it does

### Menu bar search & Quick Look
Click the SkillShelf icon in your top menu bar to search every skill on your Mac. Press `Space` (or click a skill) to read its `SKILL.md` right there, copy the prompt, or toggle it on/off in each app. Click the pin icon to keep the window floating while you work, or click **Window** (`⌘⇧L`) to open the full library.

<p align="center">
  <img src="docs/screenshots/menubar-quicklook.png" alt="SkillShelf menu bar search and Quick Look" width="840" />
</p>

### Quick search from anywhere (`⌘⇧S`)
Hit `⌘⇧S` in any app to pop open a Spotlight-style search bar. Jump to a skill, toggle it on or off (`⌘T`), copy its prompt (`⌘C`), or show its folder in Finder (`⌘O`). Inside the main window, press `⌘K` to jump straight to any skill.

<p align="center">
  <img src="docs/screenshots/spotlight-launcher.png" alt="SkillShelf quick search bar" width="760" />
</p>

### Discover & install from `skills.sh` (`⌘4`)
Open **Discover** (`⌘4`) in the sidebar to browse popular skills or search the `skills.sh` catalog, preview full `SKILL.md` instructions and bundled files before installing, and install straight into your chosen harnesses.

### SkillVault cloud sync & team packs (`vault.skillemetry.ai`)
Keep your exact skill versions in sync across Macs and cloud harnesses without leaving the app:

- **Guided 3-step setup:** Sign in with GitHub OAuth (`skillshelf://auth`), link an existing skills repository or create a private/public repo, and preview downloads and authored local uploads before syncing.
- **Toolbar cloud popover & inspector controls:** Track synced skills, local drafts, and remote team updates at a glance, publish new versions or pull updates in one click, and resolve version conflicts with a 3-way sheet (*Keep mine*, *Pull teammate's*, or *Fork to personal*).
- **Team Skill Packs:** Subscribe to shared packs by slug or `skillshelf://pack` invite link in the sidebar, see live update badges when a pack owner ships a new release, and sync namespaced `<namespace>--<slug>` folders with zero collisions.
- **Cloud harness connect cards:** Selecting **Grok Bot**, **Claude Duet**, or **Dot** in the sidebar surfaces 1-click setup for Remote MCP, a zero-Node `curl`/`python3` bootstrapper, or a signed `.zip` bundle download.

### Automatic GitHub & `skills.sh` updates
SkillShelf tracks skills installed via `skills.sh` and automatically detects upstream GitHub repositories for skills installed through plugins, git clones, or manual copies:

- **Confidence-scored matching:** Local signals (`.git/config`, Claude/Codex plugin metadata, frontmatter) plus content-verified search match skills back to their upstream `owner/repo` and group multi-skill repos into **Repo Bundles** in **Flagged** (`⌘3`) for 1-click **Link All**.
- **What Changed & 1-click updates:** Check upstream commits, inspect full-width `SKILL.md` diffs before applying, update in one click, fork into your own local version history, or revert cleanly — linking and unlinking never erases your saved local snapshots.

### Clean skill reader & sync (`⌘⇧L`)
Open the full window to browse everything as **Cards** (`⌘1`) or a **List** (`⌘2`), triage drift, broken links, and GitHub repo bundles in **Flagged** (`⌘3`), or browse new skills in **Discover** (`⌘4`). Group skills into sets to sync them across apps at once, or export `.zip` bundles for web/cloud AI tools. Click any skill to read its rendered instructions or inspect the raw `SKILL.md`.

When installed copies differ, the skill details show a **Copies differ** card. Use the location menu under the skill name to switch the copy you’re reading, or **Compare SKILL.md** to inspect two copies. Choose which copy to keep and review the affected folders before linking them to the shared vault. **Leave copies separate** closes the review and keeps the status visible.

Use the disclosure controls to collapse sidebar sections. Open **Library … → Edit Sidebar** to drag sections into order or hide a harness. The section **+** buttons open the dialogs for skill sets, harnesses, and watched folders. To restore a hidden harness, choose **Harnesses + → Show in Sidebar**.

<p align="center">
  <img src="docs/screenshots/skill-inspector.png" alt="SkillShelf skill details, upstream update indicator, harness switches, and instructions" width="840" />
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
skillshelf stats [slug] [--days <n>] [--harness <key>] [--reindex] [--json]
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

## Publishing a macOS release

Push the commit you want to release, then push a stable version tag on that commit. For example, to release 1.0.2:

```bash
git tag v1.0.2 <commit>
git push origin v1.0.2
```

Only pushed `vMAJOR.MINOR.PATCH` tags trigger the release workflow. Regular pushes to `main` can continue between releases. The hosted Apple silicon runner sets the app version from the tag and its build number from the workflow run. It signs the app and CLI, submits to Apple, staples the ticket, verifies the downloaded ZIP with Gatekeeper, and publishes it on GitHub with its signed Sparkle feed (`appcast.xml`). It then installs the candidate cask with Homebrew’s default quarantine and merges the verified version and checksum into the tap.

The GitHub Actions environment `release` needs `SIGNING_P12_BASE64` (the base64-encoded Developer ID Application identity), `SIGNING_P12_PASSWORD`, `NOTARY_PASSWORD` (Apple app-specific password for the enrolled account), `SPARKLE_PRIVATE_KEY` (the Sparkle signing key matching `SUPublicEDKey` in the app), and `TAP_TOKEN` (fine-grained token for `acfranzen/homebrew-tap` with Contents and Pull requests read/write). Restrict that environment to version tags. If a run stops after uploading, re-run the job in Actions to verify the existing ZIP and finish distribution using the same tag.
