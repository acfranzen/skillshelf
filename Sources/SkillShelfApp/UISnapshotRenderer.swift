import AppKit
import SwiftUI
import SkillShelfCore

/// Renders pixel-accurate snapshots of real macOS 26 `NSWindow` + `NSHostingController` / `NSHostingView` hierarchies.
@MainActor
enum UISnapshotRenderer {
    static func renderAll(model: AppModel, outputDir: String) async {
        try? FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)

        if let sample = model.scanResult.skills.first(where: { $0.store.key == "shared" }) ?? model.scanResult.skills.first {
            model.selectedSkillId = sample.id
        }

        // 1. Cards Gallery View (Dark Mode — Full-Width Apple Shortcuts Grid)
        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .darkAqua,
            to: "\(outputDir)/01-cards-dark.png"
        )

        // 2. Cards Gallery View (Light Mode — Full-Width Apple Shortcuts Grid)
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .aqua,
            to: "\(outputDir)/02-cards-light.png"
        )

        // 3. 3-Column List Mode (Dark Mode)
        model.browserLayoutMode = .list
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .darkAqua,
            to: "\(outputDir)/03-list-dark.png"
        )

        // 4. 3-Column Flagged Issues Triage (Select a Drift issue to verify Master Copy picker + Locations)
        model.browserLayoutMode = .list
        model.sidebarSelection = .attention
        model.selectedIssueId = model.issues.first(where: { $0.type == .drift })?.id ?? model.issues.first?.id
        await captureUnifiedWindowSnapshot(
            LibraryWindowView(model: model),
            title: "SkillShelf",
            size: CGSize(width: 1280, height: 800),
            appearance: .aqua,
            to: "\(outputDir)/04-flagged-triage.png"
        )

        // 5. Side-by-Side Diff Sheet (Dark Mode)
        if let drift = model.issues.first(where: { $0.type == .drift && $0.locations.count >= 2 }) {
            await model.showDiff(for: drift)?.value
            if let ctx = model.activeDiffContext {
                await captureDirectSheetSnapshot(
                    SkillDiffInspectorSheet(context: ctx, model: model, onClose: {}),
                    size: CGSize(width: 960, height: 600),
                    appearance: .darkAqua,
                    to: "\(outputDir)/05-diff-sheet-dark.png"
                )
            }
            model.activeDiffContext = nil
        }

        // 6. Menu Bar Liquid Glass Popover (Compact Light, Compact Dark, Expanded Quick Look Dark, Settings Dark)
        model.menuQuickLookSkillId = nil
        model.isMenuFeedExpanded = false
        await captureFloatingPanelSnapshot(
            MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
            panelSize: CGSize(
                width: DesktopShellCoordinator.compactMenuSize.width,
                height: DesktopShellCoordinator.compactMenuSize.height
            ),
            appearance: .aqua,
            to: "\(outputDir)/06-menubar-glass.png"
        )

        await captureFloatingPanelSnapshot(
            MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
            panelSize: CGSize(
                width: DesktopShellCoordinator.compactMenuSize.width,
                height: DesktopShellCoordinator.compactMenuSize.height
            ),
            appearance: .darkAqua,
            to: "\(outputDir)/06a-menubar-dark.png"
        )

        if let qlSkill = model.menuFilteredSkills.first {
            model.menuQuickLookSkillId = qlSkill.id
            await captureFloatingPanelSnapshot(
                MenuBarPopoverView(model: model, onOpenLibrary: {}, onOpenLauncher: {}, onOpenSettings: {})
                    .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous)),
                panelSize: CGSize(
                    width: DesktopShellCoordinator.expandedMenuSize.width,
                    height: DesktopShellCoordinator.expandedMenuSize.height
                ),
                appearance: .darkAqua,
                to: "\(outputDir)/06b-menubar-quicklook-dark.png"
            )
            model.menuQuickLookSkillId = nil
        }

        await captureFloatingPanelSnapshot(
            SettingsWindowView(model: model, onOpenLibrary: {}, onOpenFlaggedTriage: {}),
            panelSize: CGSize(width: 460, height: 344),
            cornerRadius: 14,
            appearance: .darkAqua,
            to: "\(outputDir)/06c-settings-dark.png"
        )

        // 7. Spotlight `⌘⇧S` Liquid Glass Launcher (Dark Mode)
        await captureFloatingPanelSnapshot(
            QuickLauncherView(model: model, onDismiss: {}, onInspectInLibrary: { _ in })
                .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)),
            panelSize: CGSize(width: 660, height: 440),
            cornerRadius: 20,
            appearance: .darkAqua,
            to: "\(outputDir)/07-spotlight-launcher.png"
        )

        // 8. Grouped Form Sheets (Add Harness & Skill Set)
        await captureDirectSheetSnapshot(
            AddHarnessModalSheet(model: model),
            size: CGSize(width: 520, height: 500),
            appearance: .aqua,
            to: "\(outputDir)/08-add-harness-sheet.png"
        )

        await captureDirectSheetSnapshot(
            SkillSetModalSheet(model: model, existing: (model.state.skillSets ?? []).first, initialSlugs: []),
            size: CGSize(width: 580, height: 620),
            appearance: .aqua,
            to: "\(outputDir)/09-skill-set-sheet.png"
        )

        // 9. Export Liquid Glass AppIcon preview PNG
        if let iconImage = NSImage(contentsOfFile: Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/AppIcon.icns").path),
           let tiff = iconImage.tiffRepresentation,
           let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: "\(outputDir)/10-app-icon.png"))
        }

        // 10. Direct Sidebar Hierarchy Verification (since WindowServer CABackdropLayer sidebar isn't read by CPU cacheDisplay)
        model.sidebarSelection = .all
        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).sidebarList,
            size: CGSize(width: 250, height: 740),
            appearance: .aqua,
            to: "\(outputDir)/11-sidebar-hierarchy.png"
        )

        // 11. Direct Cards Gallery Grid Verification (Dark & Light, bypassing NavigationSplitView scroll-pocket CABackdropLayer)
        model.browserLayoutMode = .cards
        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).cardsGalleryColumn
                .frame(width: 1360, height: 840)
                .background(Color(white: 0.115)),
            size: CGSize(width: 1360, height: 840),
            appearance: .darkAqua,
            to: "\(outputDir)/12-cards-gallery-dark.png"
        )

        await captureDirectSheetSnapshot(
            LibraryWindowView(model: model).cardsGalleryColumn
                .frame(width: 1360, height: 840)
                .background(Color(white: 0.955)),
            size: CGSize(width: 1360, height: 840),
            appearance: .aqua,
            to: "\(outputDir)/13-cards-gallery-light.png"
        )

        // 12. 2-Column Card Details Inspector Modal (Dark & Light, matching Web layout)
        if let sampleSkill = model.scanResult.skills.first(where: { $0.slug == "agent-browser" })
            ?? model.scanResult.skills.first(where: { $0.store.key == "shared" })
            ?? model.scanResult.skills.first {
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: sampleSkill, onClose: {}),
                size: CGSize(width: 1120, height: 780),
                appearance: .darkAqua,
                to: "\(outputDir)/14-card-details-modal-dark.png"
            )
            await captureDirectSheetSnapshot(
                SkillDetailPane(model: model, skill: sampleSkill, onClose: {}),
                size: CGSize(width: 1120, height: 780),
                appearance: .aqua,
                to: "\(outputDir)/15-card-details-modal-light.png"
            )
        }

        // 13. Full-Window Dark Hero Shot (1440x860: Sidebar + Unified Toolbar + 3-Column Cards Grid)
        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
        await captureDirectSheetSnapshot(
            HeroWindowShowcaseView(model: model),
            size: CGSize(width: 1440, height: 860),
            appearance: .darkAqua,
            to: "\(outputDir)/16-hero-window-dark.png"
        )

        model.sidebarSelection = .all
        model.browserLayoutMode = .cards
        model.isInspectorPresented = false
    }

    private static func captureUnifiedWindowSnapshot<V: View>(
        _ view: V,
        title: String,
        size: CGSize,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
        NSApp.appearance = NSAppearance(named: appearance)
        let hostingController = NSHostingController(rootView: view.environment(\.colorScheme, scheme))
        let window = NSWindow(contentViewController: hostingController)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.title = title
        window.appearance = NSAppearance(named: appearance)
        window.setContentSize(size)
        window.setFrameOrigin(NSPoint(x: 80, y: 80))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)

        hostingController.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(420))
        hostingController.view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let contentView = hostingController.view
        if let themeFrame = window.contentView?.superview,
           let frameRep = themeFrame.bitmapImageRepForCachingDisplay(in: themeFrame.bounds),
           let contentRep = contentView.bitmapImageRepForCachingDisplay(in: contentView.bounds) {
            themeFrame.cacheDisplay(in: themeFrame.bounds, to: frameRep)
            contentView.cacheDisplay(in: contentView.bounds, to: contentRep)

            let outImage = NSImage(size: themeFrame.bounds.size)
            outImage.lockFocus()
            let bgColor = (appearance == .darkAqua) ? NSColor(calibratedWhite: 0.12, alpha: 1.0) : NSColor(calibratedWhite: 0.96, alpha: 1.0)
            bgColor.setFill()
            NSBezierPath.fill(themeFrame.bounds)

            let contentRectInFrame = contentView.convert(contentView.bounds, to: themeFrame)
            contentRep.draw(in: contentRectInFrame)

            let toolbarHeight: CGFloat = 52
            let toolbarSrcRect = NSRect(x: 0, y: themeFrame.bounds.height - toolbarHeight, width: themeFrame.bounds.width, height: toolbarHeight)
            frameRep.draw(
                in: toolbarSrcRect,
                from: toolbarSrcRect,
                operation: .sourceOver,
                fraction: 1.0,
                respectFlipped: true,
                hints: nil
            )
            outImage.unlockFocus()

            if let tiff = outImage.tiffRepresentation,
               let outRep = NSBitmapImageRep(data: tiff),
               let png = outRep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }

    private static func captureDirectSheetSnapshot<V: View>(
        _ view: V,
        size: CGSize,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: size),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: view.environment(\.colorScheme, scheme))
        hosting.frame = NSRect(origin: .zero, size: size)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(340))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }

    private static func captureFloatingPanelSnapshot<V: View>(
        _ view: V,
        panelSize: CGSize,
        cornerRadius: CGFloat = 18,
        appearance: NSAppearance.Name,
        to path: String
    ) async {
        let pad: CGFloat = 24
        let canvasSize = NSSize(width: panelSize.width + pad * 2, height: panelSize.height + pad * 2)
        let scheme: ColorScheme = (appearance == .darkAqua) ? .dark : .light

        let composite = ZStack {
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(red: 0.08, green: 0.14, blue: 0.28), Color(red: 0.16, green: 0.11, blue: 0.26), Color(red: 0.06, green: 0.18, blue: 0.24)]
                    : [Color(red: 0.72, green: 0.85, blue: 0.98), Color(red: 0.86, green: 0.82, blue: 0.96), Color(red: 0.78, green: 0.91, blue: 0.94)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            view
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(color: .black.opacity(0.24), radius: 18, y: 8)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .environment(\.colorScheme, scheme)

        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 100, y: 100), size: canvasSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: appearance)
        window.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: composite)
        hosting.frame = NSRect(origin: .zero, size: canvasSize)
        window.contentView = hosting
        window.orderFrontRegardless()

        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        if let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            if let png = bitmap.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: path))
            }
        }

        window.orderOut(nil)
        NSApp.appearance = nil
    }
}

/// Full-window showcase composition for crisp Retina screenshots (bypasses WindowServer CABackdropLayer limitations in CPU cacheDisplay).
private struct HeroWindowShowcaseView: View {
    @Bindable var model: AppModel

    var body: some View {
        ZStack {
            Color(red: 0.11, green: 0.115, blue: 0.125)

            HStack(spacing: 0) {
                // Floating Liquid Glass Sidebar Column
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.99, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.16, green: 0.78, blue: 0.25)).frame(width: 12, height: 12)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                    LibraryWindowView(model: model).sidebarList
                        .scrollContentBackground(.hidden)
                }
                .frame(width: 244)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(white: 0.155))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
                        )
                )
                .padding(.vertical, 10)
                .padding(.leading, 10)

                // Main Unified Toolbar + 3-Column Cards Grid
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.navigationHeadline.title)
                                .font(.system(size: 15, weight: .semibold))
                            Text(model.navigationHeadline.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        // View Mode Segmented Pill
                        HStack(spacing: 2) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.14)))
                            Image(systemName: "list.bullet")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                            Image(systemName: "tablecells")
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                        }
                        .padding(3)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))

                        // Options & Add
                        toolbarPill {
                            HStack(spacing: 10) {
                                Image(systemName: "line.3.horizontal.decrease.circle")
                                Image(systemName: "plus")
                            }
                            .font(.system(size: 13.5))
                        }

                        // Rescan
                        toolbarPill {
                            Label("Rescan", systemImage: "arrow.clockwise")
                                .font(.system(size: 12.5, weight: .medium))
                        }

                        // Primary Blue Sync Sets
                        Label(model.syncActionTitle, systemImage: "arrow.triangle.2.circlepath")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.05, green: 0.56, blue: 1.0), Color(red: 0.0, green: 0.44, blue: 0.96)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            )
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))

                        // Inspect
                        toolbarPill {
                            Label("Inspect", systemImage: "doc.text.magnifyingglass")
                                .font(.system(size: 12.5, weight: .medium))
                        }

                        // Search icon
                        toolbarPill {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 13))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 14)
                    .padding(.bottom, 8)

                    LibraryWindowView(model: model).cardsGalleryColumn
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 1440, height: 860)
    }

    private func toolbarPill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(Capsule().fill(Color.white.opacity(0.08)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.11), lineWidth: 0.75))
    }
}
