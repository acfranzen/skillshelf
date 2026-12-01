import AppKit
import Observation
import Sparkle

/// Both install routes use the same menu. Sparkle or Homebrew owns the replacement and relaunch.
@MainActor @Observable
final class AppUpdates: NSObject, SPUUserDriver {
    static let autoCheckDefaultsKey = "skillshelf.updates.autoCheck"
    /// Periodic silent check cadence while SkillShelf stays running in the menu bar.
    static let backgroundCheckInterval: TimeInterval = 3_600
    /// Minimum interval between silent checks triggered by opening the popover/Library or waking from sleep.
    static let foregroundRecheckInterval: TimeInterval = 900

    enum Status: Equatable {
        case idle, checking, current, available(String), installing, failed(String)
    }

    private(set) var status: Status = .idle
    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard automaticallyChecksForUpdates != oldValue else { return }
            defaults.set(automaticallyChecksForUpdates, forKey: Self.autoCheckDefaultsKey)
            if automaticallyChecksForUpdates {
                startBackgroundSchedulerIfStarted()
                checkIfDue()
            } else {
                stopBackgroundScheduler()
            }
        }
    }

    /// Invoked once per newly discovered update version so the shell can surface a subtle Notch toast.
    @ObservationIgnored var onUpdateAvailable: ((String) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    private var brew: HomebrewUpdate?
    private var sparkle: SPUUpdater?
    private var installZIP: ((SPUUserUpdateChoice) -> Void)?
    private var lastCheck = Date.distantPast
    private var manualCheck = false
    private var version = ""
    private var isStarted = false
    @ObservationIgnored private var lastNotifiedVersion: String?
    @ObservationIgnored private var backgroundLoopTask: Task<Void, Never>?
    @ObservationIgnored private var wakeCheckTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.autoCheckDefaultsKey) == nil {
            self.automaticallyChecksForUpdates = true
        } else {
            self.automaticallyChecksForUpdates = defaults.bool(forKey: Self.autoCheckDefaultsKey)
        }
        super.init()
    }

    var title: String {
        switch status {
        case .idle: "Check for Updates…"
        case .checking: "Checking for Updates…"
        case .current: "SkillShelf is up to date"
        case .available(let version): "Update to \(version)"
        case .installing: brew == nil ? "Updating SkillShelf…" : "Updating with Homebrew…"
        case .failed: "Retry Update Check"
        }
    }

    var hint: String {
        if case .failed(let message) = status { return message }
        if case .available = status { return "Install the update and reopen SkillShelf" }
        return "Check for a new version of SkillShelf"
    }

    var enabled: Bool { status != .checking && status != .installing }

    var installedVersion: String { version }

    var channelLabel: String { brew != nil ? "Homebrew" : "Direct" }

    func start() {
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app",
              let installed = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        version = installed
        isStarted = true
        brew = HomebrewUpdate.owner(of: bundle.bundleURL)
        if brew == nil {
            sparkle = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: nil)
            do { try sparkle?.start() }
            catch { status = .failed(error.localizedDescription); return }
        }
        startBackgroundSchedulerIfStarted()
        checkIfDue()
    }

    func stop() {
        stopBackgroundScheduler()
        isStarted = false
    }

    func shouldCheckIfDue(now: Date = Date(), minimumInterval: TimeInterval = foregroundRecheckInterval) -> Bool {
        guard automaticallyChecksForUpdates, enabled, !version.isEmpty else { return false }
        if case .available = status { return false }
        return now.timeIntervalSince(lastCheck) >= minimumInterval
    }

    func checkIfDue(minimumInterval: TimeInterval = foregroundRecheckInterval) {
        guard shouldCheckIfDue(minimumInterval: minimumInterval) else { return }
        check(manual: false)
    }

    func performAction() {
        guard enabled else { return }
        if case .available(let offered) = status {
            if let brew {
                status = .installing
                Task {
                    do {
                        try await brew.beginUpgrade(to: offered)
                        NSApp.terminate(nil)
                    } catch { status = .failed(error.localizedDescription) }
                }
            } else if let reply = installZIP {
                installZIP = nil
                status = .installing
                reply(.install)
            }
        } else {
            check(manual: true)
        }
    }

    func recordAvailableVersion(_ offered: String) {
        status = .available(offered)
        guard lastNotifiedVersion != offered else { return }
        lastNotifiedVersion = offered
        onUpdateAvailable?(offered)
    }

    func configureForTesting(version: String, lastCheck: Date = .distantPast) {
        self.version = version
        self.lastCheck = lastCheck
    }

    private func startBackgroundSchedulerIfStarted() {
        guard isStarted, automaticallyChecksForUpdates else { return }
        stopBackgroundScheduler()

        let intervalSeconds = UInt64(Self.backgroundCheckInterval)
        backgroundLoopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled, let self else { break }
                self.checkIfDue(minimumInterval: Self.backgroundCheckInterval)
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.wakeCheckTask?.cancel()
                self.wakeCheckTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard !Task.isCancelled, let self else { return }
                    self.checkIfDue()
                }
            }
        }
    }

    private func stopBackgroundScheduler() {
        backgroundLoopTask?.cancel()
        backgroundLoopTask = nil
        wakeCheckTask?.cancel()
        wakeCheckTask = nil
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }

    private func check(manual: Bool) {
        guard enabled else { return }
        lastCheck = Date()
        manualCheck = manual
        if let brew {
            status = .checking
            Task {
                do {
                    if let newer = try await brew.availableVersion(current: version) {
                        recordAvailableVersion(newer)
                    } else {
                        status = manual ? .current : .idle
                    }
                } catch {
                    status = manual ? .failed(error.localizedDescription) : .idle
                }
            }
        } else if let sparkle, sparkle.canCheckForUpdates {
            status = .checking
            // Always use `checkForUpdates()` because SkillShelf drives automatic checks via its own
            // scheduler with `SUEnableAutomaticChecks == false` (where `checkForUpdatesInBackground()`
            // is a no-op). Our custom `SPUUserDriver` keeps non-manual checks completely silent.
            sparkle.checkForUpdates()
        }
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !item.isInformationOnlyUpdate else {
            status = .failed("See SkillShelf’s GitHub releases for this update.")
            reply(.dismiss)
            return
        }
        installZIP = reply
        recordAvailableVersion(item.displayVersionString)
    }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        reply(status == .installing ? .install : .dismiss)
    }

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        status = manualCheck ? .current : .idle
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        status = manualCheck || status == .installing ? .failed(error.localizedDescription) : .idle
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        installZIP = nil
        if case .available = status {
            status = .idle
        } else if status == .checking {
            status = .idle
        }
    }

    // Checks are scheduled by SkillShelf's unified timer. A download starts only when the user clicks Update.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: false, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}
    func showDownloadInitiated(cancellation: @escaping () -> Void) {}
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) {}
    func showDownloadDidReceiveData(ofLength length: UInt64) {}
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showInstallingUpdate(withApplicationTerminated terminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        if !terminated { retryTerminatingApplication() }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        status = .current
        acknowledgement()
    }
}
