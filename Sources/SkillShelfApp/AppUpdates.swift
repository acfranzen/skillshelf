import AppKit
import Observation
import Sparkle

/// Both install routes use the same menu. Sparkle or Homebrew owns the replacement and relaunch.
@MainActor @Observable
final class AppUpdates: NSObject, SPUUserDriver {
    enum Status: Equatable {
        case idle, checking, current, available(String), installing, failed(String)
    }

    private(set) var status: Status = .idle
    private var brew: HomebrewUpdate?
    private var sparkle: SPUUpdater?
    private var installZIP: ((SPUUserUpdateChoice) -> Void)?
    private var lastCheck = Date.distantPast
    private var manualCheck = false
    private var version = ""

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
        brew = HomebrewUpdate.owner(of: bundle.bundleURL)
        if brew == nil {
            sparkle = SPUUpdater(hostBundle: bundle, applicationBundle: bundle, userDriver: self, delegate: nil)
            do { try sparkle?.start() }
            catch { status = .failed(error.localizedDescription); return }
        }
        checkIfDue()
    }

    func checkIfDue() {
        guard !version.isEmpty, Date().timeIntervalSince(lastCheck) >= 86_400 else { return }
        if case .available = status { return }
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

    private func check(manual: Bool) {
        guard enabled else { return }
        lastCheck = Date()
        manualCheck = manual
        if let brew {
            status = .checking
            Task {
                do {
                    if let newer = try await brew.availableVersion(current: version) { status = .available(newer) }
                    else { status = manual ? .current : .idle }
                } catch { status = manual ? .failed(error.localizedDescription) : .idle }
            }
        } else if let sparkle, sparkle.canCheckForUpdates {
            status = .checking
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
        status = .available(item.displayVersionString)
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
        if case .available = status { status = .idle }
    }

    // Checks are scheduled by SkillShelf. A download starts only when the user clicks Update.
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
