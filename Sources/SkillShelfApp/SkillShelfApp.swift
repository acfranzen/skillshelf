import AppKit
import SwiftUI
import SkillShelfCore

@main
@MainActor
final class SkillShelfAppDelegate: NSObject, NSApplicationDelegate {
    private static var retainedDelegate: SkillShelfAppDelegate?
    private var model: AppModel!
    private var shell: DesktopShellCoordinator!

    static func main() {
        let app = NSApplication.shared
        let delegate = SkillShelfAppDelegate()
        retainedDelegate = delegate
        app.delegate = delegate
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        let openWindowOnLaunch = args.contains("--window")
        let openPopoverOnLaunch = args.contains("--popover")
        let openLauncherOnLaunch = args.contains("--launcher")
        let snapshotDirArg = args.first(where: { $0.hasPrefix("--snapshot-dir=") }).map {
            String($0.dropFirst("--snapshot-dir=".count))
        }
        let vaultSnapshotDirArg = args.first(where: { $0.hasPrefix("--vault-snapshot-dir=") }).map {
            String($0.dropFirst("--vault-snapshot-dir=".count))
        }
        let usageSnapshotDirArg = args.first(where: { $0.hasPrefix("--usage-snapshot-dir=") }).map {
            String($0.dropFirst("--usage-snapshot-dir=".count))
        }

        NSApp.setActivationPolicy((openWindowOnLaunch || snapshotDirArg != nil || vaultSnapshotDirArg != nil || usageSnapshotDirArg != nil) ? .regular : .accessory)

        let appModel = AppModel()
        let coordinator = DesktopShellCoordinator(model: appModel)
        self.model = appModel
        self.shell = coordinator

        setupMainMenu()
        coordinator.setup()

        if let vaultSnapshotDir = vaultSnapshotDirArg {
            Task { @MainActor in
                await UISnapshotRenderer.renderVaultShowcase(outputDir: vaultSnapshotDir)
                NSApp.terminate(nil)
            }
            return
        }

        let startup = appModel.start(launchArguments: args)

        if let usageSnapshotDir = usageSnapshotDirArg {
            Task { @MainActor in
                await startup.value
                await UISnapshotRenderer.renderUsageShowcase(model: appModel, outputDir: usageSnapshotDir)
                NSApp.terminate(nil)
            }
            return
        }

        if let snapshotDir = snapshotDirArg {
            Task { @MainActor in
                await startup.value
                await UISnapshotRenderer.renderAll(model: appModel, outputDir: snapshotDir)
                NSApp.terminate(nil)
            }
            return
        }

        coordinator.updates.start()

        if openWindowOnLaunch {
            coordinator.showLibraryWindow()
        } else if openPopoverOnLaunch {
            coordinator.toggleMenuPanel()
        } else if openLauncherOnLaunch {
            coordinator.toggleQuickLauncher()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            shell.showLibraryWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        shell?.prepareForTermination()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.scheme?.lowercased() == "skillshelf" {
                Task { @MainActor in
                    let handled = await model.vault.handleDeepLink(url)
                    if handled || model.vault.showingSetupSheet || model.vault.showingAddPackSheet {
                        shell.showLibraryWindow()
                    }
                }
            }
        }
    }

    // MARK: - Standard macOS Menu Bar

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu

        appMenu.addItem(withTitle: "About SkillShelf", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settingsItem = appMenu.addItem(withTitle: "Settings…", action: #selector(DesktopShellCoordinator.settingsAction), keyEquivalent: ",")
        settingsItem.target = shell
        let update = appMenu.addItem(withTitle: "Check for Updates…", action: #selector(DesktopShellCoordinator.updateAction), keyEquivalent: "")
        update.target = shell
        let cliItem = NSMenuItem(title: "Install 'skillshelf' CLI to ~/.local/bin…", action: #selector(installCLIToLocalBin), keyEquivalent: "")
        cliItem.target = self
        appMenu.addItem(cliItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide SkillShelf", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit SkillShelf", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // 2. File Menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu

        let newSetItem = NSMenuItem(title: "New Skill Set…", action: #selector(newSkillSetAction), keyEquivalent: "n")
        newSetItem.target = self
        fileMenu.addItem(newSetItem)

        let addHarnessItem = NSMenuItem(title: "Add Harness…", action: #selector(addHarnessAction), keyEquivalent: "")
        addHarnessItem.target = self
        fileMenu.addItem(addHarnessItem)

        let watchItem = NSMenuItem(title: "Watch Folders…", action: #selector(watchFoldersAction), keyEquivalent: "")
        watchItem.target = self
        fileMenu.addItem(watchItem)

        fileMenu.addItem(.separator())

        let rescanItem = NSMenuItem(title: "Rescan Skills", action: #selector(rescanMenuAction), keyEquivalent: "r")
        rescanItem.target = self
        fileMenu.addItem(rescanItem)

        let syncItem = NSMenuItem(title: "Sync All Skill Sets", action: #selector(syncMenuAction), keyEquivalent: "s")
        syncItem.keyEquivalentModifierMask = [.command, .option]
        syncItem.target = self
        fileMenu.addItem(syncItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // 3. Edit Menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu

        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        let cmdKItem = NSMenuItem(title: "Quick Jump…", action: #selector(commandKMenuAction), keyEquivalent: "k")
        cmdKItem.target = self
        editMenu.addItem(cmdKItem)

        // 4. View Menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu

        let cardsItem = NSMenuItem(title: "Cards", action: #selector(showCardsView), keyEquivalent: "1")
        cardsItem.target = self
        viewMenu.addItem(cardsItem)

        let listItem = NSMenuItem(title: "List", action: #selector(showListView), keyEquivalent: "2")
        listItem.target = self
        viewMenu.addItem(listItem)

        let flaggedItem = NSMenuItem(title: "Flagged Issues", action: #selector(showFlaggedView), keyEquivalent: "3")
        flaggedItem.target = self
        viewMenu.addItem(flaggedItem)

        let discoverItem = NSMenuItem(title: "Discover (skills.sh)", action: #selector(showDiscoverView), keyEquivalent: "4")
        discoverItem.target = self
        viewMenu.addItem(discoverItem)

        viewMenu.addItem(.separator())

        let inspectorItem = NSMenuItem(title: "Toggle Skill Inspector", action: #selector(toggleInspectorAction), keyEquivalent: "i")
        inspectorItem.keyEquivalentModifierMask = [.command, .option]
        inspectorItem.target = self
        viewMenu.addItem(inspectorItem)

        // 5. Window Menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let libItem = NSMenuItem(title: "SkillShelf Library", action: #selector(openLibraryMenuAction), keyEquivalent: "0")
        libItem.target = self
        windowMenu.addItem(libItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    @objc private func newSkillSetAction() {
        model.presentNewSkillSet()
        shell.showLibraryWindow()
    }

    @objc private func addHarnessAction() {
        model.showingAddHarnessSheet = true
        shell.showLibraryWindow()
    }

    @objc private func watchFoldersAction() {
        model.showingWatchFoldersSheet = true
        shell.showLibraryWindow()
    }

    @objc private func rescanMenuAction() {
        Task { await model.refreshScan(reason: .manual) }
    }

    @objc private func syncMenuAction() {
        model.syncNow()
    }

    @objc private func commandKMenuAction() {
        model.showingCommandK = true
        shell.showLibraryWindow()
    }

    @objc private func showCardsView() {
        if model.sidebarSelection == .attention || model.sidebarSelection == .discover { model.sidebarSelection = .all }
        model.browserLayoutMode = .cards
        shell.showLibraryWindow()
    }

    @objc private func showListView() {
        if model.sidebarSelection == .attention || model.sidebarSelection == .discover { model.sidebarSelection = .all }
        model.browserLayoutMode = .list
        shell.showLibraryWindow()
    }

    @objc private func showFlaggedView() {
        model.sidebarSelection = .attention
        shell.showLibraryWindow()
    }

    @objc private func showDiscoverView() {
        model.sidebarSelection = .discover
        shell.showLibraryWindow()
    }

    @objc private func toggleInspectorAction() {
        model.isInspectorPresented.toggle()
        shell.showLibraryWindow()
    }

    @objc private func openLibraryMenuAction() {
        shell.showLibraryWindow()
    }

    @objc private func installCLIToLocalBin() {
        let bundleCLI = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Resources/bin/skillshelf")
            .path
        guard FileManager.default.fileExists(atPath: bundleCLI) else {
            model.statusBanner = "CLI binary was not found inside app bundle."
            return
        }
        let targetDir = (model.store.userHome as NSString).appendingPathComponent(".local/bin")
        let targetLink = (targetDir as NSString).appendingPathComponent("skillshelf")
        do {
            try FileManager.default.createDirectory(atPath: targetDir, withIntermediateDirectories: true)
            if ShelfStore.isSymbolicLink(atPath: targetLink) || FileManager.default.fileExists(atPath: targetLink) {
                try FileManager.default.removeItem(atPath: targetLink)
            }
            try FileManager.default.createSymbolicLink(atPath: targetLink, withDestinationPath: bundleCLI)
            shell.presentNotchToast(
                NotchToastPayload(
                    title: "Installed CLI",
                    subtitle: "~/.local/bin/skillshelf",
                    symbol: "terminal.fill"
                )
            )
        } catch {
            model.statusBanner = error.localizedDescription
        }
    }
}
