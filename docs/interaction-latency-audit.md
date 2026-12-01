# SkillShelf interaction latency audit

November 30, 2026 · macOS 26.6.2 on Apple silicon

The findings below describe the original interaction baseline. The implementation and repeatable measurements are recorded at the end.

A single harness change took **755 ms median to release the app-wide write lock**. The filesystem write took about **1 ms**. The intervening full catalog refresh accounts for nearly all the delay. This reproduces a delay in the reported range for skill switches and subsequent write actions. The reported delay when switching windows or pressing ordinary navigation buttons remains a separate finding to verify on screen.

## Measured before the next UI frame

The optimized app model used 500 generated skills, three harness links per skill, and 20 independent copies. Timing started at the action handler. The measurement ends when the model releases its pending state. Window events, SwiftUI observers, and display composition were outside this measurement.

| Action | Trials | Handler returned | Filesystem work | Write done to controls unlocked | Total to unlock |
| --- | ---: | ---: | ---: | ---: | ---: |
| Single harness toggle, warm | 7 | 0.02 ms | 1.16 ms | 751 ms | **755 ms** |
| Single toggle while a rescan was already running | 1 | 0.03 ms | 1.51 ms | 1,533 ms | **1,536 ms** |
| 100-skill pack change in one harness | 3 | 0.09 ms | 95 ms | 705 ms | **807 ms** |

Repeated values are medians. Warm single toggles ranged from 720 to 765 ms. The overlapping run published two catalogs. All writes completed successfully. The same harness also measured 21 Cards/List state assignments at **0.002 ms median** with no view attached. That isolates the assignment from downstream rendering.

### Offscreen rendering

A separate optimized benchmark rendered the production Markdown view to a 640 × 650 bitmap. Ordinary formatted documents took around **3 ms** after SwiftUI warmed up. A document with 160 rows and eight formatted columns took **141 ms on the first render and 114 ms median on repeats**. Its parser took under 1 ms. A 500-row, four-column stress case took **182 ms median** for one document and **374 ms** on a repeated run with a second document kept in layout at zero opacity. The two-document experiment illustrates the cost of retaining hidden views. It used a simplified SwiftUI layout, with no AppKit window or display compositor. [MarkdownView.swift](../Sources/SkillShelfApp/MarkdownView.swift#L169)

## Where the UI can lose time

1. **A confirmed skill write keeps every write action locked until the whole library refreshes.** The app sets pending state, waits for version work, performs the write, then awaits the scan and any queued follow-up before releasing the gate. Single-app writes can show their confirmed value early. The pack master switch derives its value from the last published scan. Let confirmed controls reflect the affected records immediately and finish the originating write independently of catalog reconciliation. Keep serialization for conflicting filesystem writes. The version wait was only a few milliseconds in this fixture, so it was secondary here. [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1148) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1259) · [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L1135)
2. **The Library keeps two expensive view trees alive after the first List or Flagged visit.** Cards remains mounted while the split view is visible. The split stays mounted at zero opacity when Cards returns. Its detail column can create an inline Inspector while the Cards overlay creates a second Inspector for the same selection. Keep the outer window, split navigation and toolbar stable, and mount the active content and reader only. Store scroll position and selection separately if they need to survive remounting. Lay out large Markdown tables in batches when the document needs them. [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L29) · [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L1058) · [MarkdownView.swift](../Sources/SkillShelfApp/MarkdownView.swift#L169)
3. **Several keyboard and menu commands re-order and activate the Library before changing its state.** When the Library is already key and the app is active, these calls are redundant. The toolbar mode switch bypasses them, providing a comparison for an on-screen trace. Opening a cold window also creates the hosting controller and native window, while reopening after close changes the app back from accessory mode. Skip redundant activation for an already active window and time genuine activation separately. [SkillShelfApp.swift](../Sources/SkillShelfApp/SkillShelfApp.swift#L203) · [GlassPanelController.swift](../Sources/SkillShelfApp/GlassPanelController.swift#L620) · [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L418)
4. **Button feedback varies by surface.** The toolbar and list use a custom mouse-down bridge. Cards use a tap gesture that recognizes at release and has no button press styling. The status item also listens on mouse-up. Give navigation controls immediate pressed feedback and preserve keyboard and accessibility actions. Separately, some menu settings and Flagged dismissals still perform state file work synchronously and should defer it if those specific buttons lag. [MotionTokens.swift](../Sources/SkillShelfApp/MotionTokens.swift#L213) · [LibraryWindowView.swift](../Sources/SkillShelfApp/LibraryWindowView.swift#L1530) · [GlassPanelController.swift](../Sources/SkillShelfApp/GlassPanelController.swift#L184) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1485) · [AppModel.swift](../Sources/SkillShelfApp/AppModel.swift#L1559)

The configured menu panel entrance is 130 ms, Quick Look expansion is 160 ms, and the modal entrance is 180 ms. Those are transition durations. They do not account for a 600 ms wait before any reaction appears. [MotionTokens.swift](../Sources/SkillShelfApp/MotionTokens.swift#L28)

## Native measurement status

Three independent reviews covered AppKit window activation, input handling, and SwiftUI rendering. The instrumented release copy built successfully, but the native-control session expired before it produced input or window samples. The installed app binary also differs from the current workspace release. The timings above identify specific bottlenecks in the workspace code, with actual mouse-to-frame timing on the installed app still open.

The on-screen comparison needs four separate marks for each action: input down/up, handler entry, state change or key-window notification, and the first frame with usable content. Run cold and warm Library, menu panel, and Launcher opens. Compare toolbar Cards/List clicks with the keyboard equivalents. Repeat Inspector opens with a short skill and a large table. Use the event timestamp for input timing. An AppKit update notification marks a window update request, which occurs before display and cannot establish when pixels reached the screen. [Apple NSEvent timestamp](https://developer.apple.com/documentation/appkit/nsevent/timestamp?changes=_7_4&language=objc) · [Apple NSWindow update](https://developer.apple.com/documentation/appkit/nswindow/update%28%29?language=objc)

## Implementation follow-up

Single and pack toggles release their controls after the disk write and project confirmed harness entries until the newest scan arrives. A scan that overlapped a write cannot replace that confirmed state. Structural edits wait for their catalog update. Cards and List mount one browsing surface at a time, keep separate scroll offsets, and use native press feedback. A key Library skips repeated window activation, and large Markdown tables render in lazy batches.

The opt-in suite observed the single-write controls ready in **2.1 ms median** and the 100-skill pack controls ready in **99.7 ms median**. Their catalog updates finished in **908 ms** and **966 ms**, respectively. One toggle during an existing rescan released the controls in **4.1 ms**. The suite’s 500-skill fixture includes archive payloads. Use that same fixture and suite version to compare releases. The release build, 25 regular tests, and the manual suite passed. Native click-to-frame timing remains unverified. [Performance suite and native trace procedure](performance-suite.md)

## December 1 Library window measurements

On main revision `f842194`, a layout change rebuilt the browser, its native controls, and the selected skill’s inspector. The release benchmark timed layout selection through the next AppKit layout and display pass in a 1280 × 800 window with 500 synthetic skills. Each warm value is the median of 11 switches after the first visit.

| Selected skill | Cards → List, first visit | Cards → List, warm | List → Cards, warm |
| --- | ---: | ---: | ---: |
| Short instructions | 477 → 107 ms | 191 → 32 ms | 64 → 25 ms |
| 160 × 8 Markdown table | 358 → 133 ms | 251 → 42 ms | 67 → 30 ms |

The updated Library creates each pane on its first visit, retains it for return visits, and detaches the inactive pane from the window. The narrow inspector lays out its sections as they approach the viewport. The opt-in benchmark checks the window hierarchy on each switch. Physical mouse input and compositor presentation fall outside these timings. [Run the benchmark](performance-suite.md#cards-and-list-window-benchmark)

A separate check sent mouse-down and mouse-up events to the toolbar segments in a three-skill fixture. It verified that List displayed a scrollable pane with a nonzero visible area and that the return click restored Cards. Timing ran from app-local event delivery through AppKit display. Warm Cards → List medians over three return visits fell from 128 to 38 ms for the short skill and from 275 to 61 ms for the large table. First clicks took 135 and 191 ms respectively on the updated build.

In the broader 500-skill release suite, a broad Library search updated its model in 3.5 ms median. Single-skill and 100-skill pack toggles accepted the next write after 2.1 ms and 80 ms median. Startup published the cached catalog at 35 ms and the refreshed catalog at 587 ms in one run.
