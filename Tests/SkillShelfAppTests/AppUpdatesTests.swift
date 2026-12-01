import Foundation
import Testing
@testable import SkillShelfApp

@Suite("AppUpdates auto-check scheduling")
@MainActor
struct AppUpdatesTests {
    private func makeIsolatedDefaults() -> (UserDefaults, String) {
        let suite = "com.skillemetry.skillshelf.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    @Test("Automatically checks for updates defaults to true and persists across instances")
    func autoCheckPreferencePersists() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let first = AppUpdates(defaults: defaults)
        #expect(first.automaticallyChecksForUpdates == true)

        first.automaticallyChecksForUpdates = false
        let second = AppUpdates(defaults: defaults)
        #expect(second.automaticallyChecksForUpdates == false)

        second.automaticallyChecksForUpdates = true
        let third = AppUpdates(defaults: defaults)
        #expect(third.automaticallyChecksForUpdates == true)
    }

    @Test("shouldCheckIfDue respects cooldown, preference, and already-available state")
    func checkIfDueGating() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let updates = AppUpdates(defaults: defaults)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Before start (no version), never due
        #expect(updates.shouldCheckIfDue(now: t0) == false)

        // First check with a version is immediately due
        updates.configureForTesting(version: "1.2.1", lastCheck: .distantPast)
        #expect(updates.shouldCheckIfDue(now: t0) == true)

        // Within 15-minute foreground cooldown -> not due
        updates.configureForTesting(version: "1.2.1", lastCheck: t0)
        #expect(updates.shouldCheckIfDue(now: t0.addingTimeInterval(600)) == false)

        // After 15 minutes -> due again
        #expect(updates.shouldCheckIfDue(now: t0.addingTimeInterval(AppUpdates.foregroundRecheckInterval)) == true)

        // Disabled auto-check -> never due
        updates.automaticallyChecksForUpdates = false
        #expect(updates.shouldCheckIfDue(now: t0.addingTimeInterval(10_000)) == false)
        updates.automaticallyChecksForUpdates = true

        // Once an update is already available -> skip further automatic checks
        updates.recordAvailableVersion("1.2.2")
        #expect(updates.shouldCheckIfDue(now: t0.addingTimeInterval(10_000)) == false)
    }

    @Test("onUpdateAvailable notifies once per newly discovered version")
    func notifiesOncePerVersion() {
        let (defaults, suite) = makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let updates = AppUpdates(defaults: defaults)
        var notified: [String] = []
        updates.onUpdateAvailable = { notified.append($0) }

        updates.recordAvailableVersion("1.2.2")
        updates.recordAvailableVersion("1.2.2")
        updates.recordAvailableVersion("1.2.3")

        #expect(notified == ["1.2.2", "1.2.3"])
        #expect(updates.status == .available("1.2.3"))
        #expect(updates.title == "Update to 1.2.3")
    }
}
