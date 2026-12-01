# Comparing SkillShelf release performance

The benchmark is opt-in. Run it from each release’s source checkout on the same Mac with Xcode and Swift configured. The script builds an optimized test runner, generates a synthetic home, and writes one JSON file with individual timings, medians, and p95 values. The generated libraries and all action writes use that synthetic home.

```bash
bash Scripts/benchmark_performance.sh --label v1.1.0 --output /tmp/skillshelf-v1.1.0.json
bash Scripts/benchmark_performance.sh --label v1.2.0 --output /tmp/skillshelf-v1.2.0.json
bash Scripts/benchmark_performance.sh --compare /tmp/skillshelf-v1.1.0.json /tmp/skillshelf-v1.2.0.json
```

Run the first two commands in their respective checkouts. The default is 500 skills, three links per skill, up to 20 independent drift copies, and five samples. Choose a larger sample count for tail comparisons. A p95 from five samples is the slowest of those five. Use the same `--skills` and `--samples` options for both runs. Source releases that carry the suite support automated comparisons. Older packaged releases can be compared with the native procedure below.

| Metric group | Measured work |
| --- | --- |
| `startup`, `scan`, `cache`, `catalog`, `triage` | First cached and fresh catalog publication, full scan, cached decode, catalog preparation, and issue detection |
| `library`, `menu`, `launcher`, `quickJump` | Search, result reuse, sort, and Cards/List model update |
| `toggle` | Handler return, write controls available, and catalog reconciliation for a single link, a pack, and a write during rescan |
| `versions`, `archive`, `folder`, `sync` | Baselines, version lookup, ZIP and installer generation, folder probing, and sync without exports |
| `render` | Offscreen SwiftUI layout and rasterization for a short document and a 160 × 8 formatted table |

`toggle.*.ready` records when the harness first observes that the model accepts another write. `toggle.*.reconciled` records when it observes that the scan has settled. Both are sampled at roughly 1 ms intervals. Startup, initial baselines, and the toggle during an existing rescan are one-shot scenarios. Repeat entire runs to compare those. These and the offscreen render measurements cover application work before presentation.

## Cards and List window benchmark

Run the hosted Library benchmark on macOS from each release checkout.

```bash
SKILLSHELF_RUN_BENCHMARKS=1 SKILLSHELF_BENCHMARK_HOSTED_LIBRARY=1 \
  swift test -c release --build-system native --filter hostedLibrarySwitching
```

The test opens a 1280 × 800 Library window with 500 synthetic skills. It switches layouts with a short skill selected and again with a 160-row, eight-column table selected. Each direction reports the first switch and the median of 11 return visits. Timing starts at the layout selection and ends after AppKit lays out and draws the window. Use the screen-recording procedure below to include mouse delivery and display presentation.

## Native window and button timings

Generate a fixture for the native pass with `--native-fixture /tmp/skillshelf-native-fixture`. Use a new directory. This adds a small Performance Fixture Plugin for the pack switch. The first 20 skills have drift copies for the Compare Diff check. Wait for the initial version labels before opening local history. Quit any running SkillShelf instance so the copy being measured receives its hotkeys. Launch the packaged app executable from Terminal with the same fixture for each release.

```bash
SKILLEMETRY_TEST_HOME=/tmp/skillshelf-native-fixture \
SKILLEMETRY_HOME=/tmp/skillshelf-native-fixture/.skillemetry \
"/path/to/SkillShelf.app/Contents/MacOS/SkillShelf" --trace-interactions
```

Record the process in Instruments with a trace that includes signposts. The `com.skillemetry.skillshelf` subsystem and `Window Interaction` category include local input delivery, cold or warm window method intervals, activation requests, and the Library becoming key. A keyboard event captured by the global hotkey handler can bypass the local event monitor. For input-to-visible timing, record the screen and the input edge on a common timeline. Window ordering, activation request return, and Instruments method duration each describe an earlier stage.

Use the same display refresh rate, window dimensions, fixture, and accessibility motion setting for each release. Record at least five warm trials separately from first-open trials.

| Interaction | Frames to mark |
| --- | --- |
| Menu bar icon, Quick Launcher hotkey, Library hotkey | First visible shell and first usable search or Library content. Sample both cold and warm opens, and Library activation from another app. |
| Cards/List toolbar and shortcuts, Flagged sidebar | Press feedback and first content in the selected view. Scroll first to check the saved Cards and List positions. |
| Card, List row, and menu Quick Look | Press feedback, first reader content, and the first usable controls. Include the last synthetic skill, which contains the large table. |
| Single switch, pack switch, and a switch during Rescan | Pending feedback, confirmed switch value, and the point when another write is accepted. Recreate the fixture before another release if the native pass changed it. |
| Rendered/Raw, Compare Diff, version history, and Add Harness | Press feedback and first useful content or local progress. Distinguish a fetch or file operation from its confirmation. |

Measure visible latency as frame difference divided by recording frames per second. Inspect the input and window signposts alongside that observation to localize a regression. The [interaction audit](interaction-latency-audit.md) explains the gaps this separation exposed.
