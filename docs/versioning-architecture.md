# Skill Versioning Architecture (SkillShelf → SkillVault → Skillemetry)

This document defines the versioning model for **SkillShelf** (local Mac app + CLI), **SkillVault** (future cloud team registry), and **Skillemetry** (skill telemetry & evals).

## Design Principles

1. **Invisible to non-technical teams:** No Git jargon, no merge conflicts, no SemVer math in the default UI. Users see `v1`, `v2`, `v3`, a status (`Up to date`, `Draft`, `Update available`), a **Publish** button, and a **History** list with 1-click **Restore**.
2. **Explicit publish boundaries for Skillemetry:** Local edits stay as a private **Draft** until explicitly published. That guarantees clean, intentional version boundaries (`v1` vs `v2`) for telemetry and A/B comparisons.
3. **Immutable content-addressed snapshots:** Every published version is an immutable `.zip` archive plus metadata (`contentHash`, `parentHash`, `versionNumber`, `publishedAt`, `note`, `author`). The local snapshot format maps 1:1 to a future SkillVault cloud API and OpenAI/Anthropic skill bundle APIs.
4. **Spec-compliant `SKILL.md` interop:** Follows the `agentskills.io` open standard (`metadata.version`) while dual-reading legacy top-level `version` fields.

---

## 1. Local Storage Layout

All version state lives inside SkillShelf's existing store root (`~/.skillemetry/shelf/`):

```text
~/.skillemetry/shelf/
├── state.json                  # Existing app/harness/set state
├── manifest.json               # Existing canonical vault manifest
├── versions.json               # Skill version index & lockfile (Schema v1)
└── versions/
    └── <slug>/
        ├── v1-<hash8>.zip      # Immutable bundle snapshot for v1
        ├── v2-<hash8>.zip      # Immutable bundle snapshot for v2
        └── ...
```

The canonical working copy remains at `~/.agents/skills/<slug>/` (symlinked into Claude Code, Codex, Cursor, Gemini/Antigravity, etc.).

---

## 2. Data Contract (`versions.json`)

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-11-30T17:00:00.000Z",
  "skills": {
    "blog-writer": {
      "slug": "blog-writer",
      "currentVersion": 2,
      "activeChannel": "default",
      "pinnedVersion": null,
      "provenance": {
        "kind": "local",
        "sourceRef": null,
        "upstreamVersion": null,
        "upstreamHash": null,
        "checkedAt": null
      },
      "versions": [
        {
          "versionNumber": 1,
          "label": "v1",
          "semver": "1.0.0",
          "contentHash": "9f86d081884c7d65...",
          "parentHash": null,
          "fileCount": 4,
          "sizeBytes": 12480,
          "archivePath": "~/.skillemetry/shelf/versions/blog-writer/v1-9f86d081.zip",
          "note": "Initial published version",
          "author": "acfranzen",
          "publishedAt": "2026-11-29T18:10:00.000Z"
        },
        {
          "versionNumber": 2,
          "label": "v2",
          "semver": "2.0.0",
          "contentHash": "4b227777d4dd1fc6...",
          "parentHash": "9f86d081884c7d65...",
          "fileCount": 4,
          "sizeBytes": 13102,
          "archivePath": "~/.skillemetry/shelf/versions/blog-writer/v2-4b227777.zip",
          "note": "Tighter intro and CTA rules",
          "author": "acfranzen",
          "publishedAt": "2026-11-30T17:00:00.000Z"
        }
      ]
    }
  }
}
```

### Derived Status (Computed Live Against Working Copy)

Comparing the working copy's `DirectoryFingerprint.contentHash` (from `SkillScanner.computeDirectoryFingerprint`) against `versions.last`:

| Condition | Local Status | UI Copy |
| :--- | :--- | :--- |
| No published versions yet | `unpublished` | `Draft` (or `Unpublished`) |
| Working hash == current published version hash | `clean` | `v2 · Up to date` |
| Working hash != current published version hash | `draft` | `Draft ahead of v2` |
| `provenance.upstreamHash` != latest local hash (future SkillVault / GitHub check) | `updateAvailable` | `Update available` |

---

## 3. `SKILL.md` Frontmatter Rules

- **Read priority:**
  1. Nested `metadata.version` (official `agentskills.io` / Anthropic spec)
  2. Top-level `version` (legacy / OpenAI / Gemini community skills)
- **Write behavior (only on explicit `Publish` or `Restore`):**
  - Never mutate `SKILL.md` during background scans or passive editing.
  - On **Publish**, write `metadata.version: "<semver or vN>"` cleanly into YAML frontmatter (updating an existing `metadata.version` line in place or inserting a `metadata:` block while preserving all other frontmatter keys and body formatting).
  - Never modify `name` or `description` automatically, preserving progressive-disclosure triggers across Claude, Codex, and Gemini.

---

## 4. Lifecycle Operations

### Publish (`skillshelf version publish <slug> [--note "..."] [--semver "..."]`)
1. Locate canonical skill folder (`~/.agents/skills/<slug>`).
2. Compute next `versionNumber` (`(latest?.versionNumber ?? 0) + 1`) and label (`vN`).
3. Update `metadata.version` in `SKILL.md` (preserving existing content).
4. Recompute `DirectoryFingerprint` (`contentHash`, `fileCount`, `sizeBytes`) **after** frontmatter update so the recorded hash matches the exact bytes on disk and inside the snapshot.
5. Guard against no-op duplicate publish (if `contentHash == latest.contentHash`, unless `--force` is passed).
6. Write immutable `.zip` snapshot to `~/.skillemetry/shelf/versions/<slug>/v<N>-<hash8>.zip`.
7. Append `SkillVersionRecord` to `versions.json` and update `currentVersion`.

### Restore (`skillshelf version restore <slug> <version>`)
1. Resolve target version (`v1`, `1`, or `1.0.0`).
2. If working copy has unsaved draft changes (`workingHash != currentVersion.contentHash`), silently back up the current working copy to `~/.skillemetry/shelf/backups/<slug>/pre-restore-<timestamp>/` so no work is ever lost.
3. Extract the target `.zip` snapshot into a temporary directory and atomically replace `~/.agents/skills/<slug>` (preserving all harness symlinks that point to `~/.agents/skills/<slug>`).
4. Update `currentVersion` in `versions.json`.

### Diff (`skillshelf version diff <slug> [<from>] [<to>]`)
- Default: diffs `SKILL.md` between the **latest published version** and the **current working draft**.
- Explicit: diffs `SKILL.md` between any two published versions (`v1` vs `v2`) by reading `SKILL.md` out of their `.zip` archives into temporary memory/files and running `SkillTriage.computeDiff`.

---

## 5. Future Cloud Contract: SkillVault & Skillemetry

### SkillVault Cloud API (1:1 mapping from local snapshots)
- `POST /v1/orgs/{org}/skills/{slug}/versions` — uploads `vN-<hash8>.zip` + `contentHash`, `parentHash`, `note`, `semver`. Server validates `parentHash == currentDefault.contentHash` (returns `409 Conflict` if a teammate published first → UI shows *"Keep mine / Use teammate's / Save as copy"*).
- `GET /v1/orgs/{org}/skills/{slug}` — returns `defaultVersion`, `latestVersion`, and version metadata list.
- `POST /v1/orgs/{org}/skills/{slug}/default` — sets team default version (`default_version: 2`, enabling instant team-wide rollback if `v2` regresses).

### Skillemetry Attribution
Every telemetry event or eval run tags:
- `skillSlug` (e.g. `blog-writer`)
- `skillVersion` (e.g. `v2` / `2`)
- `contentHash` (exact SHA-256 of the skill directory, distinguishing clean `v2` runs from local `draft` runs)

This lets Skillemetry cleanly compare **`v1` vs `v2`** pass rates, latency, and token usage, and flag when a newly published version regresses.
