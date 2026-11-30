# SkillShelf performance audit

November 30, 2026 · Current working tree · macOS 26.6.2 on Apple silicon

The biggest measured delay is repeated file work. A 500-skill scan rose from **442 ms to 1.68 s** when each skill was linked into three harnesses. A no-export sync on that linked library took **4.04 s**. The most direct responsiveness fixes are to keep file work out of click and typing handlers, scan each real skill directory once, and reuse search results across rows.

## Measured baseline

### Scanning, startup, and sync

| Operation | 100 skills | 500 skills | 500 skills, three harness links each | 1,000 skills |
| --- | ---: | ---: | ---: | ---: |
| Scan and save index | 96 ms | 442 ms | 1,680 ms | 829 ms |
| Decode cached index | 1.6 ms | 8.2 ms | 13.2 ms | 16.6 ms |
| Detect issues | 0.3 ms | 1.5 ms | 4.4 ms | 3.6 ms |
| Compute all version statuses | 151 ms | 1,030 ms | 963 ms | 2,040 ms |
| Create initial version baselines | 323 ms | 1,780 ms | 1,970 ms | 4,000 ms |
| Core sync without export bundles | 316 ms | 1,750 ms | 4,040 ms | 3,050 ms |

The optimized core ran against local fixtures with six generated files and about 24 KiB per skill. Repeated values are medians of five runs. Each initial baseline was measured once on a fresh fixture. The linked and canonical 500-skill fixtures each returned 500 skill records. Files were generated before timing.

A separate 500-skill fixture synced a 100-skill set to one target and generated an export. It took **2.13 s** with 100 link changes and **2.19–2.21 s** on two unchanged runs that still rebuilt the export. Disabling a 100-skill pack on one harness took **88 ms** for the file mutation in one run, with the subsequent scan excluded.

### Search and action handlers

| Operation | Smaller fixture | Larger fixture |
| --- | ---: | ---: |
| Cached model initialization before window setup | 21 ms at 250 skills | 81 ms at 1,000 skills |
| Library search, broad match for one keystroke | 1.9 ms at 250 | 8.0 ms at 1,000 |
| Clear search and restore the full Library | 5.0 ms at 250 | 20.8 ms at 1,000 |
| Sort the full Library | 5.2 ms at 250 | 20.8 ms at 1,000 |
| Menu bar search, 12 reads of the same result getter | 4.4 ms at 250 | 17.3 ms at 1,000 |
| Quick Launcher search, 12 reads of the same result getter | 3.4 ms at 250 | 13.9 ms at 1,000 |
| Watch Folders recursive probe | 40 ms at 100 | 173 ms at 500 and 1,049 ms at 2,000 |
| Archive preparation | 16 ms for one 1 MiB skill | 321 ms for a 16-skill, 16 MiB installer |

The optimized model timings are medians of 7–11 calls. Both libraries included 18 independent drift copies and one broken link. The 12-read scenarios demonstrate the cost of repeated evaluations. One getter read at 1,000 skills took 1.4 ms for menu bar search and 1.1 ms for Launcher search. Native rendering determines how often the getters actually run. The probe and archive values are medians of 10 sequential core calls. A second installer fixture at roughly 24 KiB per source measured 118 ms for 100 skills and 589 ms for 500.

Two candidate bottlenecks were small on this fixture. Entering Flagged took 0.54 ms in the model at 1,000 skills, with 19 issues. The local Compare handler took about 0.10 ms for a short drift diff. Block parsing took about 0.38 ms for a 130-section Markdown document. Inline formatting, native text layout, scrolling and actual presentation were outside those timers.

## Findings and recommended changes

These findings describe the audited baseline. The implementation results are recorded below.

### P1 · Remove work that blocks input

- **Library search, sorting and sidebar.** Clearing search or sorting the complete Library spends about 21 ms in the model alone at 1,000 skills. Filtering and sorting run on the main thread, blank searches can collapse and sort twice, and the collapse hashes full prompts even for groups with a single copy. Compute reusable comparison fields once per scan, avoid the duplicate collapse and skip unrelated skill-list work when entering Flagged. Preserve matching, sort and duplicate semantics. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L717) · [HierarchyAndDiff.swift](../Sources/SkillShelfCore/HierarchyAndDiff.swift#L528)
- **Menu bar, Quick Launcher, Command-K and the Skill Set picker.** Cache one result array per query and scan revision. Limit the default list before mapping and reuse normalized search fields while preserving each surface's matching rules. Row rendering, hovering and arrow keys should reuse results for the current query. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1090) · [MenuBarPopoverView.swift](../Sources/SkillShelfApp/MenuBarPopoverView.swift#L461) · [QuickLauncherView.swift](../Sources/SkillShelfApp/QuickLauncherView.swift#L115) · [ShelfModals.swift](../Sources/SkillShelfApp/ShelfModals.swift#L398)
- **Watch Folders and Add Harness.** Watch Folders recursively probes on every applicable edit on the main thread. Reuse Add Harness's debounced background probe and ignore results from superseded paths. Clear the inline state when the field is emptied. The forms currently show existence and counts, so a count-only probe is a candidate if the background probe still takes too long. [ShelfModals.swift](../Sources/SkillShelfApp/ShelfModals.swift#L187) · [ShelfModals.swift](../Sources/SkillShelfApp/ShelfModals.swift#L547) · [Scanner.swift](../Sources/SkillShelfCore/Scanner.swift#L24)
- **Inspector More, ZIP and installer actions.** The More menu builder prepares a ZIP before the export action is selected. Several installer actions generate archives and scripts before showing the save panel. Start that work on an explicit action, show the destination chooser as soon as possible, then generate and copy on a worker. [SkillInspectorSheet.swift](../Sources/SkillShelfApp/SkillInspectorSheet.swift#L1267) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1733)
- **Skill switches, pack switches and Flagged repairs.** The click can do filesystem work on the main thread, then wait for a full scan to show confirmed state. The scan guard also drops a refresh requested while another scan is active. Serialize writes, update the affected row once the write is confirmed, and queue one follow-up when a running scan predates the write. Batch the repeated state reads and writes for pack operations. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L570) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1148) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1399) · [Store.swift](../Sources/SkillShelfCore/Store.swift#L448)

### P1 · Shorten scans and background work

- **Canonical paths.** Resolve path and harness provenance first, then read, parse and hash once per resolved skill directory. Preserve each harness location and continue to compare independent directories for drift. Reuse the resulting fingerprint for version status and the sync manifest where the same file set and fingerprint semantics apply. [Scanner.swift](../Sources/SkillShelfCore/Scanner.swift#L306) · [Scanner.swift](../Sources/SkillShelfCore/Scanner.swift#L512) · [VersionStore.swift](../Sources/SkillShelfCore/VersionStore.swift#L295) · [SyncEngine.swift](../Sources/SkillShelfCore/SyncEngine.swift#L578)
- **Startup and rescan.** Model initialization loads cached data and prepares Library structures before constructing the desktop shell. Move cache loading and derivation off the UI thread and publish one usable snapshot. Keep the last snapshot visible during a refresh. The existing scan timer ends before issue detection and presentation-cache work, and the same boundary clears the busy state. Extend the measurement and busy state through publication. [SkillShelfApp.swift](../Sources/SkillShelfApp/SkillShelfApp.swift#L29) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L369) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L570)
- **Versions, watcher and sync.** A scan schedules baseline generation and a whole-library status pass. The silent startup update check can schedule an additional pass even with no upstream entries. Refresh affected versions, coalesce overlapping jobs and discard results from obsolete revisions. Use watcher paths to identify affected work after the canonical-path change is in place. Measure sync's discovery, changes, exports, re-scan and manifest work separately, then skip confirmed unchanged exports when the expected output still exists. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L449) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1881) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L2011) · [SyncEngine.swift](../Sources/SkillShelfCore/SyncEngine.swift#L408)

### P2 · Profile rendering and secondary actions

- **Cards, List, Flagged and Inspector.** Keep the existing shared window and split-view shell. List mounts the selected Inspector immediately, and Quick Look and Inspector format Markdown on the UI thread. Measure first actionable frame separately from the animation settling. Prioritize inline formatting, native layout and the long-document viewport if profiling shows stalls. The local Diff already uses lazy rows. Profile oversized upstream diffs separately because that view eagerly builds the content. [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L29) · [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L1058) · [MarkdownView.swift](../Sources/SkillShelfApp/MarkdownView.swift#L14) · [SkillInspectorSheet.swift](../Sources/SkillShelfApp/SkillInspectorSheet.swift#L633)
- **Panel opens, pinning and activity.** The menu bar panel, Launcher and full Library window retain their hosting views after first construction. Time cold and warm opens separately. Check whether Quick Look panel expansion can keep search interactive before the existing 160 ms transition settles. Keep activity and pinning immediate and keep the current animation unless a trace shows avoidable delay. [GlassPanelController.swift](../Sources/SkillShelfApp/GlassPanelController.swift#L242) · [GlassPanelController.swift](../Sources/SkillShelfApp/GlassPanelController.swift#L494) · [GlassPanelController.swift](../Sources/SkillShelfApp/GlassPanelController.swift#L620) · [MotionTokens.swift](../Sources/SkillShelfApp/MotionTokens.swift#L28)
- **Version history, local Compare, publish and restore.** Open a local Compare shell promptly and reserve loading feedback for a slow read or diff. Run snapshot creation and restoration off the UI thread. Retain upstream history across reopenings, show a separate request failure with Retry and keep the previously displayed result during revalidation. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1504) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1950) · [SkillInspectorSheet.swift](../Sources/SkillShelfApp/SkillInspectorSheet.swift#L341)
- **skills.sh update and install.** Requests check repositories serially and suppress individual failures. The completion toast can report all up to date after zero successful checks. The install subprocess waits with undrained output pipes and lacks a deadline. Bound concurrent checks, count successful and failed repositories, drain subprocess output, set a deadline and use actual phases for network work. [SkillsShLockfile.swift](../Sources/SkillShelfCore/SkillsShLockfile.swift#L190) · [SkillsShLockfile.swift](../Sources/SkillShelfCore/SkillsShLockfile.swift#L495) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L2011)

## Where loading feedback belongs

| Surface | Recommended behavior |
| --- | --- |
| Cards/List, sidebar, sort, search, keyboard navigation, Preview/Raw, copy, pin | Keep immediate pressed, focused or selected feedback. If a large query needs a worker, keep previous results visible and replace them once the newest query resolves. |
| First Library, menu bar or Launcher open | Show the shell and accept input promptly. With no cache, show “Finding skills…” in the results area after about 150–200 ms. Present the empty state after discovery completes. |
| Rescan | Preserve visible skills, search and selection. Use “Refreshing skills…” beside the initiating control until the new snapshot is available. Keep background watcher refreshes quiet unless an error needs attention. |
| Single toggle, repair or pack change | Mark the affected control or row pending immediately. Tell the user what is happening if the operation continues. Report completed and total for a batch only when counts are available. Keep failures visible next to the relevant action. |
| Add/watch folder, export, diff or snapshot | Show the form, save panel or diff header first. After roughly 150–200 ms, use local copy such as “Checking folder…”, “Preparing ZIP…” or “Comparing copies…”. Keep the last valid result or form values when retry is possible. |
| Sync sets and skills.sh operations | Use real phases such as “Scanning sources…”, “Linking skills…”, “Building exports…” and “Refreshing Library…”. Use counts for known totals and indeterminate progress for network stages. Keep the initiating surface's status visible through completion. The notch toast can echo the action. |

## Verification and follow-up measurement

- The release app built successfully and all 11 existing tests passed. An isolated native app with 251 synthetic skill entries and 19 Flagged issues verified Cards/List switching, Flagged and local Compare, focused Library search, Inspector Rendered/Raw, Command-K, Rescan, and enabling a skill in a synthetic harness.
- The source audit covered the menu bar, Quick Look, standalone Launcher, secondary forms, activity and notifications, version workflow, sync and exports. Standalone panel verification was interrupted. Live network integrations, click-to-frame latency, scrolling smoothness and real-library performance remain unmeasured.
- Suggested targets for the implementation pass are a p95 of 100 ms from a warm click to usable content, a p95 of 16 ms for synchronous search/model work at 1,000 local skills, and immediate pending feedback for writes. Measure both the first useful frame and completion separately. Record cold/warm cases, 100/500/1,000 skills, independent copies and multiple harness links. Use traces for open, toggle, search and scroll, with operation markers for scan, publish and sync. Compare to this baseline before changing rendering or tuning animation durations.

## Implementation follow-up

Independent before/after runs used the same 500-skill generator and optimized builds. Values are five-run medians.

| Operation | Before | After |
| --- | ---: | ---: |
| Scan, three harness links per skill | 1.481 s | 0.959 s |
| Sync with no exports, three harness links per skill | 4.542 s | 1.718 s |
| Scan, canonical directories only | 433 ms | 466 ms |
| Sync with no exports, canonical directories only | 1.886 s | 924 ms |

The biggest improvement is the linked library. The canonical-only test had a 33 ms slower scan median on this run. Sync still builds requested export bundles because current fingerprints do not cover all inputs that determine ZIP equivalence. Watcher requests are coalesced and still use complete catalog reconciliation, which preserves discovery and drift handling on moves and deletes.

On the 1,000-skill model fixture, sorting the full Library fell from 20.8 ms to 0.56 ms, and a broad search update fell from 8.0 ms to 6.8 ms. Clearing search and repeated menu bar or Launcher result reads fell below the 0.01 ms reporting precision because those paths reuse prepared results. These timings exclude native rendering. The production build and 19 tests passed.
