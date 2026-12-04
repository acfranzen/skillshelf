import AppKit
import SwiftUI
import Carbon
import os
import UserNotifications
import SkillShelfCore

/// Borderless key-capable panel that dismisses cleanly on Escape or click-outside unless pinned.
final class FloatingGlassPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onResignUnpinned: (() -> Void)?
    var dismissesOnResignKey: Bool = true

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func resignKey() {
        super.resignKey()
        if dismissesOnResignKey {
            onResignUnpinned?()
        }
    }
}

/// Wraps any SwiftUI hierarchy inside macOS 26's native `NSGlassEffectView`.
@MainActor
enum GlassContainerBuilder {
    static func makeHostedGlassView<Content: View>(
        rootView: Content,
        size: NSSize,
        cornerRadius: CGFloat = 18
    ) -> NSView {
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: size))
        glass.cornerRadius = cornerRadius
        glass.autoresizingMask = [.width, .height]
        glass.wantsLayer = true
        glass.layer?.cornerRadius = cornerRadius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true

        let contentContainer = NSView(frame: NSRect(origin: .zero, size: size))
        contentContainer.autoresizingMask = [.width, .height]
        contentContainer.wantsLayer = true
        contentContainer.layer?.cornerRadius = cornerRadius
        contentContainer.layer?.cornerCurve = .continuous
        contentContainer.layer?.masksToBounds = true
        contentContainer.addSubview(hosting)
        glass.contentView = contentContainer
        return glass
    }
}

/// Carbon-based global shortcut manager (`⌘⇧S` Spotlight Launcher, `⌘⇧L` Library Window) — zero TCC prompts.
@MainActor
final class GlobalHotKeyCenter {
    static let shared = GlobalHotKeyCenter()

    var onQuickLauncher: (() -> Void)?
    var onOpenLibrary: (() -> Void)?

    private var launcherHotKeyRef: EventHotKeyRef?
    private var libraryHotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?

    func registerDefaults() {
        guard eventHandlerRef == nil else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ -> OSStatus in
            guard let eventRef else { return noErr }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            if status == noErr {
                let id = hotKeyID.id
                Task { @MainActor in
                    if id == 1 {
                        GlobalHotKeyCenter.shared.onQuickLauncher?()
                    } else if id == 2 {
                        GlobalHotKeyCenter.shared.onOpenLibrary?()
                    }
                }
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )

        let modifiers = UInt32(cmdKey | shiftKey)
        let launcherID = EventHotKeyID(signature: OSType(0x534B5348), id: 1) // 'SKSH' 1 -> ⌘⇧S
        RegisterEventHotKey(UInt32(kVK_ANSI_S), modifiers, launcherID, GetApplicationEventTarget(), 0, &launcherHotKeyRef)

        let libraryID = EventHotKeyID(signature: OSType(0x534B5348), id: 2) // 'SKSH' 2 -> ⌘⇧L
        RegisterEventHotKey(UInt32(kVK_ANSI_L), modifiers, libraryID, GetApplicationEventTarget(), 0, &libraryHotKeyRef)
    }
}

/// Persists and resolves the SkillShelf library window's frame and native full-screen state.
enum LibraryWindowGeometry {
    static let frameDefaultsKey = "skillshelf.libraryWindow.frame"
    static let fullScreenDefaultsKey = "skillshelf.libraryWindow.fullScreen"
    static let minimumSize = NSSize(width: 960, height: 580)
    static let fallbackSize = NSSize(width: 1280, height: 800)

    static func loadFrame(from defaults: UserDefaults) -> NSRect? {
        guard let raw = defaults.string(forKey: frameDefaultsKey), !raw.isEmpty else {
            return nil
        }
        let rect = NSRectFromString(raw)
        guard rect.width.isFinite, rect.height.isFinite, rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.width > 0, rect.height > 0 else {
            return nil
        }
        return rect
    }

    static func saveFrame(_ frame: NSRect, to defaults: UserDefaults) {
        guard frame.width.isFinite, frame.height.isFinite, frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width > 0, frame.height > 0 else {
            return
        }
        defaults.set(NSStringFromRect(frame), forKey: frameDefaultsKey)
    }

    static func loadFullScreen(from defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: fullScreenDefaultsKey)
    }

    static func saveFullScreen(_ isFullScreen: Bool, to defaults: UserDefaults) {
        defaults.set(isFullScreen, forKey: fullScreenDefaultsKey)
    }

    static func defaultFrame(for visibleFrame: NSRect?) -> NSRect {
        guard let visibleFrame, visibleFrame.width > 0, visibleFrame.height > 0 else {
            return NSRect(origin: .zero, size: fallbackSize)
        }
        let width = min(visibleFrame.width, max(fallbackSize.width, floor(visibleFrame.width * 0.90)))
        let height = min(visibleFrame.height, max(fallbackSize.height, floor(visibleFrame.height * 0.90)))
        let x = floor(visibleFrame.minX + (visibleFrame.width - width) / 2)
        let y = floor(visibleFrame.minY + (visibleFrame.height - height) / 2)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    static func resolvedFrame(
        savedFrame: NSRect?,
        screens: [NSRect],
        primaryScreen: NSRect?,
        minimumSize: NSSize = minimumSize
    ) -> NSRect {
        let validScreens = screens.filter { $0.width > 0 && $0.height > 0 }
        let fallbackScreen = (primaryScreen.flatMap { ($0.width > 0 && $0.height > 0) ? $0 : nil }) ?? validScreens.first

        guard let savedFrame, savedFrame.width > 0, savedFrame.height > 0 else {
            return defaultFrame(for: fallbackScreen)
        }

        let intersectingScreen = validScreens
            .map { screen -> (NSRect, CGFloat) in
                let overlap = screen.intersection(savedFrame)
                let area = overlap.isNull ? 0 : overlap.width * overlap.height
                return (screen, area)
            }
            .filter { $0.1 > 0 }
            .max(by: { $0.1 < $1.1 })?
            .0

        guard let targetScreen = intersectingScreen ?? fallbackScreen else {
            return NSRect(
                origin: savedFrame.origin,
                size: NSSize(
                    width: max(minimumSize.width, savedFrame.width),
                    height: max(minimumSize.height, savedFrame.height)
                )
            )
        }

        let width = min(targetScreen.width, max(minimumSize.width, savedFrame.width))
        let height = min(targetScreen.height, max(minimumSize.height, savedFrame.height))

        let x: CGFloat
        let y: CGFloat
        if intersectingScreen != nil {
            x = min(max(savedFrame.minX, targetScreen.minX), targetScreen.maxX - width)
            y = min(max(savedFrame.minY, targetScreen.minY), targetScreen.maxY - height)
        } else {
            x = floor(targetScreen.minX + (targetScreen.width - width) / 2)
            y = floor(targetScreen.minY + (targetScreen.height - height) / 2)
        }
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

/// Coordinates the minimal Menu Bar `NSStatusItem`, anchored Search + Quick Look `NSPanel`, Spotlight `⌘⇧S` Launcher, native macOS notifications, and on-demand `NSWindow`.
@MainActor
final class DesktopShellCoordinator: NSObject, NSWindowDelegate, UNUserNotificationCenterDelegate {
    static let compactMenuSize = NSSize(width: 520, height: 460)
    static let expandedMenuSize = NSSize(width: 900, height: 472)

    let model: AppModel
    private let windowDefaults: UserDefaults

    let updates = AppUpdates()
    private var statusItem: NSStatusItem?
    private var menuPanel: FloatingGlassPanel?
    private var launcherPanel: FloatingGlassPanel?
    private var notchPanel: NSPanel?
    private var libraryWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var isTransitioningLibraryFullScreen: Bool = false
    private var isClosingLibraryWindow: Bool = false
    private var isTerminating: Bool = false
    private var pendingLibraryFullScreenRestore: Bool = false
    private var toastDismissTask: Task<Void, Never>?
    private var toastState = NotchToastViewModel()
    private var toastAnimationGeneration: Int = 0
    private var menuPanelAnimationGeneration: Int = 0
    private var launcherAnimationGeneration: Int = 0
    private var didRequestNotificationAuth: Bool = false
    private var interactionEventMonitor: Any?

    private static let interactionSignposter: OSSignposter? = CommandLine.arguments.contains("--trace-interactions")
        ? OSSignposter(subsystem: "com.skillemetry.skillshelf", category: "Window Interaction")
        : nil

    private var activeInteractionSignposter: OSSignposter? {
        guard let signposter = Self.interactionSignposter, signposter.isEnabled else { return nil }
        return signposter
    }

    private static var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
            && !CommandLine.arguments.contains(where: { $0.hasPrefix("--snapshot-dir=") })
    }

    init(model: AppModel, windowDefaults: UserDefaults = .standard) {
        self.model = model
        self.windowDefaults = windowDefaults
        super.init()

        model.onStatusBadgeChanged = { [weak self] totalSkills, issuesCount in
            self?.updateStatusButton(totalSkills: totalSkills, issuesCount: issuesCount)
        }
        model.onToast = { [weak self] payload in
            self?.presentNotchToast(payload)
        }
        model.onSystemNotification = { [weak self] payload in
            self?.postSystemNotification(payload)
        }
        model.onMenuLayoutChanged = { [weak self] in
            self?.syncMenuPanelGeometryAndBehavior(animated: true)
        }
        model.onOpenLibraryRequested = { [weak self] in
            self?.showLibraryWindow()
        }
        updates.onUpdateAvailable = { [weak self] version in
            self?.presentNotchToast(NotchToastPayload(
                title: "SkillShelf \(version) Available",
                subtitle: "Open SkillShelf to install",
                symbol: "arrow.down.circle.fill"
            ))
        }
    }

    func setup() {
        if let signposter = Self.interactionSignposter, interactionEventMonitor == nil {
            interactionEventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseUp, .keyDown]
            ) { event in
                if signposter.isEnabled {
                    switch event.type {
                    case .leftMouseDown: signposter.emitEvent("Input Mouse Down")
                    case .leftMouseUp: signposter.emitEvent("Input Mouse Up")
                    case .keyDown: signposter.emitEvent("Input Key Down")
                    default: break
                    }
                }
                return event
            }
        }
        setupStatusItem()
        setupNotificationsIfAvailable()
        GlobalHotKeyCenter.shared.onQuickLauncher = { [weak self] in
            self?.toggleQuickLauncher()
        }
        GlobalHotKeyCenter.shared.onOpenLibrary = { [weak self] in
            self?.showLibraryWindow()
        }
        GlobalHotKeyCenter.shared.registerDefaults()
        updateStatusButton(totalSkills: model.uniqueSkillCount, issuesCount: model.issues.count)
    }

    // MARK: - Minimal Top Bar Status Item (Icon Only — CodexBar Style)

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = FlightNodeMenuBarIcon.makeTemplateImage(pointSize: 16)
            button.imagePosition = .imageOnly
            button.title = ""
            button.target = self
            button.action = #selector(handleStatusItemClick(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        }
        self.statusItem = item
    }

    private func updateStatusButton(totalSkills: Int, issuesCount: Int) {
        guard let button = statusItem?.button else { return }
        button.image = FlightNodeMenuBarIcon.makeTemplateImage(pointSize: 16)
        button.imagePosition = .imageOnly
        button.title = ""
        if issuesCount > 0 {
            button.toolTip = "SkillShelf — \(totalSkills) skills · \(issuesCount) flagged"
        } else if totalSkills > 0 {
            button.toolTip = "SkillShelf — \(totalSkills) skills"
        } else {
            button.toolTip = "SkillShelf"
        }
    }

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open SkillShelf Window (⌘⇧L)", action: #selector(openLibraryAction), keyEquivalent: "")
            menu.addItem(withTitle: "Spotlight Search (⌘⇧S)", action: #selector(openLauncherAction), keyEquivalent: "")
            menu.addItem(withTitle: "Settings…", action: #selector(settingsAction), keyEquivalent: ",")
            menu.addItem(.separator())
            let update = menu.addItem(withTitle: updates.title, action: #selector(updateAction), keyEquivalent: "")
            update.toolTip = updates.hint
            menu.addItem(withTitle: "Rescan Skills", action: #selector(rescanAction), keyEquivalent: "r")
            menu.addItem(withTitle: model.syncActionTitle, action: #selector(syncNowAction), keyEquivalent: "")
            menu.addItem(.separator())
            menu.addItem(withTitle: "Quit SkillShelf", action: #selector(quitAction), keyEquivalent: "q")
            for item in menu.items { item.target = self }
            statusItem?.menu = menu
            statusItem?.button?.performClick(nil)
            statusItem?.menu = nil
            return
        }
        toggleMenuPanel()
    }

    @objc private func openLibraryAction() { showLibraryWindow() }
    @objc private func openLauncherAction() { toggleQuickLauncher() }
    @objc func settingsAction() { showSettingsWindow() }
    @objc private func rescanAction() { Task { await model.refreshScan(reason: .manual) } }
    @objc private func syncNowAction() { model.syncNow() }
    @objc func updateAction() { updates.performAction() }
    @objc private func quitAction() { NSApp.terminate(nil) }

    // MARK: - Anchored Topbar Search + Expandable Quick Look Popover

    private var desiredMenuPanelSize: NSSize {
        model.menuQuickLookSkill != nil ? Self.expandedMenuSize : Self.compactMenuSize
    }

    func toggleMenuPanel() {
        if let panel = menuPanel, panel.isVisible, !panel.ignoresMouseEvents {
            if model.isMenuPinned && !panel.isKeyWindow {
                panel.makeKeyAndOrderFront(nil)
                return
            }
            closeMenuPanel()
            return
        }
        showMenuPanel()
    }

    func showMenuPanel() {
        let signposter = activeInteractionSignposter
        let phase: StaticString = menuPanel == nil ? "Open Menu Cold" : "Open Menu Warm"
        let interval = signposter?.beginInterval(phase)
        defer { if let interval { signposter?.endInterval(phase, interval) } }

        updates.checkIfDue()
        launcherPanel?.orderOut(nil)

        let size = desiredMenuPanelSize
        if menuPanel == nil {
            let panel = FloatingGlassPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.onEscape = { [weak self] in
                guard let self else { return }
                if self.model.menuQuickLookSkillId != nil {
                    self.model.menuQuickLookSkillId = nil
                } else {
                    self.closeMenuPanel()
                }
            }
            panel.onResignUnpinned = { [weak self] in
                self?.closeMenuPanel()
            }

            let view = MenuBarPopoverView(
                model: model, updates: updates,
                onClosePopover: { [weak self] in
                    self?.closeMenuPanel()
                },
                onOpenLibrary: { [weak self] in
                    guard let self else { return }
                    if !self.model.isMenuPinned {
                        self.closeMenuPanel()
                    }
                    self.showLibraryWindow()
                },
                onOpenLauncher: { [weak self] in
                    self?.closeMenuPanel()
                    self?.toggleQuickLauncher()
                },
                onOpenSettings: { [weak self] in
                    self?.closeMenuPanel()
                    self?.showSettingsWindow()
                }
            )
            panel.contentView = GlassContainerBuilder.makeHostedGlassView(rootView: view, size: size, cornerRadius: 18)
            self.menuPanel = panel
        }

        applyMenuPinBehavior()
        guard let panel = menuPanel else { return }
        menuPanelAnimationGeneration += 1
        panel.ignoresMouseEvents = false
        let targetFrame = computeMenuPanelFrame(size: size)

        if SkillemetryMotion.prefersReducedMotion {
            panel.setFrame(targetFrame, display: true, animate: false)
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
            model.menuFocusToken &+= 1
            return
        }

        if !panel.isVisible {
            panel.setFrame(targetFrame.offsetBy(dx: 0, dy: 5), display: true, animate: false)
            panel.alphaValue = 0
        }
        panel.makeKeyAndOrderFront(nil)
        model.menuFocusToken &+= 1

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = SkillemetryMotion.popoverEnterDuration
            ctx.timingFunction = SkillemetryMotion.caEaseOut
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = 1
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    func closeMenuPanel() {
        model.isMenuPinned = false
        guard let panel = menuPanel, panel.isVisible else { return }
        menuPanelAnimationGeneration += 1
        let gen = menuPanelAnimationGeneration
        panel.ignoresMouseEvents = true

        let duration = SkillemetryMotion.prefersReducedMotion
            ? SkillemetryMotion.reducedMotionFadeDuration
            : SkillemetryMotion.popoverExitDuration

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = SkillemetryMotion.caEaseOut
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.menuPanelAnimationGeneration == gen else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
            }
        })
    }

    private func applyMenuPinBehavior() {
        guard let panel = menuPanel else { return }
        panel.dismissesOnResignKey = !model.isMenuPinned
        panel.level = model.isMenuPinned ? .floating : .popUpMenu
        panel.isMovableByWindowBackground = model.isMenuPinned
    }

    private func syncMenuPanelGeometryAndBehavior(animated: Bool) {
        guard let panel = menuPanel else { return }
        applyMenuPinBehavior()
        guard panel.isVisible else { return }

        let targetSize = desiredMenuPanelSize
        if abs(panel.frame.width - targetSize.width) > 1 || abs(panel.frame.height - targetSize.height) > 1 {
            let targetFrame: NSRect
            if model.isMenuPinned {
                let activeScreen = panel.screen ?? NSScreen.main
                let vf = activeScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
                var x = panel.frame.minX
                x = max(vf.minX + 8, min(x, vf.maxX - targetSize.width - 8))
                let y = max(vf.minY + 8, panel.frame.maxY - targetSize.height)
                targetFrame = NSRect(x: x, y: y, width: targetSize.width, height: targetSize.height)
            } else {
                targetFrame = computeMenuPanelFrame(size: targetSize)
            }
            applyMenuPanelFrame(targetFrame, animated: animated)
        }
    }

    private func applyMenuPanelFrame(_ targetFrame: NSRect, animated: Bool) {
        guard let panel = menuPanel else { return }
        if !animated || SkillemetryMotion.prefersReducedMotion {
            panel.setFrame(targetFrame, display: true, animate: false)
            return
        }
        let isExpanding = targetFrame.width > panel.frame.width || targetFrame.height > panel.frame.height
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = isExpanding ? SkillemetryMotion.panelExpandDuration : SkillemetryMotion.panelCollapseDuration
            ctx.timingFunction = SkillemetryMotion.caEaseOut
            ctx.allowsImplicitAnimation = true
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private func computeMenuPanelFrame(size: NSSize) -> NSRect {
        if let button = statusItem?.button, let btnWindow = button.window {
            let rectInWindow = button.convert(button.bounds, to: nil)
            let screenRect = btnWindow.convertToScreen(rectInWindow)
            let screenFrame = btnWindow.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var x = round(screenRect.midX - Self.compactMenuSize.width / 2)
            x = max(screenFrame.minX + 8, min(x, screenFrame.maxX - size.width - 8))
            let y = screenRect.minY - size.height - 6
            return NSRect(x: x, y: y, width: size.width, height: size.height)
        } else {
            let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let x = max(vf.minX + 8, vf.maxX - size.width - 24)
            let y = vf.maxY - size.height - 8
            return NSRect(x: x, y: y, width: size.width, height: size.height)
        }
    }

    // MARK: - Native macOS Notifications (`UNUserNotificationCenter`)

    private func setupNotificationsIfAvailable() {
        guard Self.canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        if model.notificationsEnabled {
            ensureNotificationAuthorizationIfNeeded()
        }
    }

    private func ensureNotificationAuthorizationIfNeeded() {
        guard Self.canUseUserNotifications, !didRequestNotificationAuth else { return }
        didRequestNotificationAuth = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postSystemNotification(_ payload: SystemNotificationPayload) {
        guard Self.canUseUserNotifications, model.notificationsEnabled else { return }
        ensureNotificationAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = payload.title
        content.body = payload.body
        content.sound = .default

        switch payload.action {
        case .openFlaggedTriage:
            content.userInfo = ["action": "flagged"]
        case .quickLookSkill(let slug):
            content.userInfo = ["action": "quickLook", "slug": slug]
        }

        let request = UNNotificationRequest(
            identifier: payload.identifier,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let action = userInfo["action"] as? String
        let slug = userInfo["slug"] as? String
        completionHandler()

        Task { @MainActor [weak self] in
            guard let self else { return }
            if action == "quickLook", let slug {
                self.model.openMenuQuickLook(forSlug: slug)
                self.showMenuPanel()
            } else if action == "flagged" {
                self.model.sidebarSelection = .attention
                self.showLibraryWindow()
            } else {
                self.showMenuPanel()
            }
        }
    }

    // MARK: - Spotlight-Style Floating Liquid Glass Launcher (⌘⇧S)

    func toggleQuickLauncher() {
        if let panel = launcherPanel, panel.isVisible, !panel.ignoresMouseEvents {
            closeLauncherPanel()
            return
        }

        let signposter = activeInteractionSignposter
        let phase: StaticString = launcherPanel == nil ? "Open Launcher Cold" : "Open Launcher Warm"
        let interval = signposter?.beginInterval(phase)
        defer { if let interval { signposter?.endInterval(phase, interval) } }

        if !model.isMenuPinned {
            closeMenuPanel()
        }

        let size = NSSize(width: 660, height: 440)
        if launcherPanel == nil {
            let panel = FloatingGlassPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
            panel.onEscape = { [weak self] in
                self?.closeLauncherPanel()
            }
            panel.onResignUnpinned = { [weak self] in
                self?.closeLauncherPanel()
            }
            let view = QuickLauncherView(
                model: model,
                onDismiss: { [weak self] in
                    self?.closeLauncherPanel()
                },
                onInspectInLibrary: { [weak self] skill in
                    self?.closeLauncherPanel()
                    if self?.model.sidebarSelection == .attention || self?.model.sidebarSelection == .discover {
                        self?.model.sidebarSelection = .all
                    }
                    self?.model.selectedSkillId = skill.id
                    self?.model.isInspectorPresented = true
                    self?.showLibraryWindow()
                }
            )
            panel.contentView = GlassContainerBuilder.makeHostedGlassView(rootView: view, size: size, cornerRadius: 20)
            self.launcherPanel = panel
        }

        model.launcherQuery = ""
        model.launcherSelectedIndex = 0
        model.launcherFocusToken += 1
        guard let panel = launcherPanel else { return }
        launcherAnimationGeneration += 1
        panel.ignoresMouseEvents = false
        panel.alphaValue = 1
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) ?? NSScreen.main
        let vf = activeScreen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let x = round(vf.midX - size.width / 2)
        let y = round(vf.maxY - size.height - vf.height * 0.16)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func closeLauncherPanel() {
        guard let panel = launcherPanel, panel.isVisible else { return }
        launcherAnimationGeneration += 1
        let gen = launcherAnimationGeneration
        panel.ignoresMouseEvents = true

        let duration = SkillemetryMotion.prefersReducedMotion
            ? SkillemetryMotion.reducedMotionFadeDuration
            : SkillemetryMotion.commandExitDuration

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = duration
            ctx.timingFunction = SkillemetryMotion.caEaseOut
            ctx.allowsImplicitAnimation = true
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self, weak panel] in
            Task { @MainActor in
                guard let self, let panel, self.launcherAnimationGeneration == gen else { return }
                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.ignoresMouseEvents = false
            }
        })
    }

    // MARK: - Top-Center Liquid Glass Capsule Toast (Manual Feedback)

    func presentNotchToast(_ payload: NotchToastPayload) {
        toastDismissTask?.cancel()
        toastAnimationGeneration += 1
        let gen = toastAnimationGeneration
        toastState.payload = payload

        guard let screen = NSScreen.main else { return }
        let fullFrame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        let notchHeight: CGFloat = safeTop > 0 ? safeTop : 0
        toastState.hardwareNotchHeight = notchHeight
        let chinHeight: CGFloat = 44
        let islandHeight: CGFloat = notchHeight + chinHeight
        let size = NSSize(width: 400, height: islandHeight + 12)

        if notchPanel == nil {
            let panel = UnconstrainedNotchPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]

            let hosting = NSHostingView(rootView: NotchToastView(viewModel: toastState))
            hosting.sizingOptions = []
            hosting.frame = NSRect(origin: .zero, size: size)
            panel.contentView = hosting
            self.notchPanel = panel
        }

        guard let panel = notchPanel else { return }
        let x = round(fullFrame.midX - size.width / 2)
        // Flush with (+1pt bleed into) the top edge of the screen so it merges seamlessly with the hardware notch
        let y = round(fullFrame.maxY - size.height + 1)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        panel.contentView?.frame = NSRect(origin: .zero, size: size)
        panel.alphaValue = 1
        panel.orderFrontRegardless()

        if !toastState.isPresented {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.toastAnimationGeneration == gen else { return }
                self.toastState.isPresented = true
            }
        }

        guard !payload.isLoading else { return }
        toastDismissTask = Task { @MainActor [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(2.6))
            guard let self, !Task.isCancelled, self.toastAnimationGeneration == gen else { return }
            self.toastState.isPresented = false
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, self.toastAnimationGeneration == gen else { return }
            panel?.orderOut(nil)
        }
    }

    // MARK: - On-Demand Full Library Window (`⌘⇧L` — Shows in Dock/⌘Tab While Open)

    func showLibraryWindow() {
        updates.checkIfDue()
        if NSApp.isActive, let libraryWindow, libraryWindow.isKeyWindow, libraryWindow.isVisible {
            return
        }

        let signposter = activeInteractionSignposter
        let phase: StaticString = libraryWindow == nil ? "Open Library Cold" : "Open Library Warm"
        let interval = signposter?.beginInterval(phase)
        defer { if let interval { signposter?.endInterval(phase, interval) } }

        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        isClosingLibraryWindow = false
        let wasVisible = libraryWindow?.isVisible ?? false

        if libraryWindow == nil {
            let hostingController = NSHostingController(rootView: LibraryWindowView(model: model))
            hostingController.sizingOptions = []
            let window = NSWindow(contentViewController: hostingController)
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.collectionBehavior.insert(.fullScreenPrimary)
            window.toolbarStyle = .unified
            window.title = "SkillShelf"
            window.minSize = LibraryWindowGeometry.minimumSize
            window.isReleasedWhenClosed = false
            window.delegate = self

            let screens = NSScreen.screens.map(\.visibleFrame)
            let primaryScreen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            let initialFrame = LibraryWindowGeometry.resolvedFrame(
                savedFrame: LibraryWindowGeometry.loadFrame(from: windowDefaults),
                screens: screens,
                primaryScreen: primaryScreen
            )
            window.setFrame(initialFrame, display: false)
            if screens.isEmpty {
                window.center()
            }
            self.libraryWindow = window
        } else if !wasVisible, let window = libraryWindow, !window.styleMask.contains(.fullScreen) {
            let screens = NSScreen.screens.map(\.visibleFrame)
            let primaryScreen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            let restoredFrame = LibraryWindowGeometry.resolvedFrame(
                savedFrame: LibraryWindowGeometry.loadFrame(from: windowDefaults) ?? window.frame,
                screens: screens,
                primaryScreen: primaryScreen
            )
            window.setFrame(restoredFrame, display: false)
        }

        if !wasVisible,
           let window = libraryWindow,
           LibraryWindowGeometry.loadFullScreen(from: windowDefaults),
           !window.styleMask.contains(.fullScreen) {
            pendingLibraryFullScreenRestore = true
        }

        libraryWindow?.makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            let activation = signposter?.beginInterval("Request Library Activation")
            NSApp.activate(ignoringOtherApps: true)
            if let activation { signposter?.endInterval("Request Library Activation", activation) }
        }
    }

    func prepareForTermination() {
        isTerminating = true
        if let window = libraryWindow, window.isVisible, !isClosingLibraryWindow {
            persistLibraryWindowState(window)
        }
    }

    private func persistLibraryWindowState(_ window: NSWindow) {
        let isFullScreen = window.styleMask.contains(.fullScreen)
        LibraryWindowGeometry.saveFullScreen(isFullScreen, to: windowDefaults)
        if !isFullScreen && !isTransitioningLibraryFullScreen {
            LibraryWindowGeometry.saveFrame(window.frame, to: windowDefaults)
        }
    }

    private func persistLibraryNormalFrameIfAppropriate(_ window: NSWindow) {
        guard window === libraryWindow,
              !isTransitioningLibraryFullScreen,
              !isClosingLibraryWindow,
              !isTerminating,
              !window.styleMask.contains(.fullScreen) else {
            return
        }
        LibraryWindowGeometry.saveFrame(window.frame, to: windowDefaults)
    }

    private func restorePendingLibraryFullScreenIfNeeded() {
        guard pendingLibraryFullScreenRestore,
              let window = libraryWindow,
              window.isVisible,
              !isClosingLibraryWindow,
              !isTransitioningLibraryFullScreen,
              !window.styleMask.contains(.fullScreen) else {
            return
        }
        pendingLibraryFullScreenRestore = false
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, window === self.libraryWindow,
                  window.isVisible,
                  !self.isClosingLibraryWindow,
                  !self.isTransitioningLibraryFullScreen,
                  !window.styleMask.contains(.fullScreen) else {
                return
            }
            window.toggleFullScreen(nil)
        }
    }

    // MARK: - Dedicated Settings Window (`⌘,`)

    func showSettingsWindow() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }

        if settingsWindow == nil {
            let rootView = SettingsWindowView(
                model: model,
                updates: updates,
                onOpenLibrary: { [weak self] in
                    self?.showLibraryWindow()
                },
                onOpenFlaggedTriage: { [weak self] in
                    self?.model.sidebarSelection = .attention
                    self?.showLibraryWindow()
                }
            )
            let hostingController = NSHostingController(rootView: rootView)
            let window = NSWindow(contentViewController: hostingController)
            window.styleMask = [.titled, .closable]
            window.title = "SkillShelf Settings"
            window.setContentSize(NSSize(width: 460, height: 396))
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.settingsWindow = window
        }

        settingsWindow?.makeKeyAndOrderFront(nil)
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func windowDidMove(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            persistLibraryNormalFrameIfAppropriate(window)
        }
    }

    func windowDidResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            persistLibraryNormalFrameIfAppropriate(window)
        }
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        if let window = notification.object as? NSWindow {
            persistLibraryNormalFrameIfAppropriate(window)
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === libraryWindow {
            isTransitioningLibraryFullScreen = true
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === libraryWindow {
            isTransitioningLibraryFullScreen = false
            LibraryWindowGeometry.saveFullScreen(true, to: windowDefaults)
        }
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        if window === libraryWindow {
            isTransitioningLibraryFullScreen = false
        }
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === libraryWindow {
            isTransitioningLibraryFullScreen = true
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === libraryWindow {
            isTransitioningLibraryFullScreen = false
            if !isClosingLibraryWindow && !isTerminating {
                LibraryWindowGeometry.saveFullScreen(false, to: windowDefaults)
            }
        }
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        if window === libraryWindow {
            isTransitioningLibraryFullScreen = false
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === libraryWindow {
            isClosingLibraryWindow = true
            persistLibraryWindowState(sender)
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        let closing = notification.object as? NSWindow
        if let closing, closing === libraryWindow {
            pendingLibraryFullScreenRestore = false
            if !isClosingLibraryWindow {
                isClosingLibraryWindow = true
                persistLibraryWindowState(closing)
            }
        }
        let libraryStillVisible = (libraryWindow != nil && libraryWindow !== closing && libraryWindow!.isVisible)
        let settingsStillVisible = (settingsWindow != nil && settingsWindow !== closing && settingsWindow!.isVisible)
        if !libraryStillVisible && !settingsStillVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        activeInteractionSignposter?.emitEvent("Library Became Key")
        if let window = notification.object as? NSWindow, window === libraryWindow {
            restorePendingLibraryFullScreenIfNeeded()
        }
    }
}

/// NSPanel subclass that allows positioning flush at `screen.frame.maxY` over the MacBook notch
/// without AppKit clamping the window below the menu bar.
private final class UnconstrainedNotchPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}
