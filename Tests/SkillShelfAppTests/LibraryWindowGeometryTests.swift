import AppKit
import Foundation
import Testing
@testable import SkillShelfApp

@MainActor
struct LibraryWindowGeometryTests {
    @Test("Default frame scales to 90% of visible screen and centers")
    func defaultFrameScaling() {
        let display = NSRect(x: 0, y: 0, width: 1728, height: 1080)
        let frame = LibraryWindowGeometry.defaultFrame(for: display)
        #expect(frame == NSRect(x: 86, y: 54, width: 1555, height: 972))

        let smallDisplay = NSRect(x: 0, y: 0, width: 1100, height: 700)
        let smallFrame = LibraryWindowGeometry.defaultFrame(for: smallDisplay)
        #expect(smallFrame == smallDisplay)

        let headlessFrame = LibraryWindowGeometry.defaultFrame(for: nil)
        #expect(headlessFrame.size == LibraryWindowGeometry.fallbackSize)
    }

    @Test("Dragged full-screen visibleFrame persists and restores edge-to-edge")
    func fullVisibleFrameRoundTrip() throws {
        let suite = "SkillShelfWindowGeometryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let primary = NSRect(x: 0, y: 38, width: 1728, height: 1042)
        LibraryWindowGeometry.saveFrame(primary, to: defaults)

        let loaded = LibraryWindowGeometry.loadFrame(from: defaults)
        #expect(loaded == primary)

        let resolved = LibraryWindowGeometry.resolvedFrame(
            savedFrame: loaded,
            screens: [primary],
            primaryScreen: primary
        )
        #expect(resolved == primary)
    }

    @Test("Multi-monitor frame stays on its monitor and recenters if that monitor disconnects")
    func multiMonitorResolution() {
        let builtIn = NSRect(x: 0, y: 0, width: 1512, height: 944)
        let external = NSRect(x: 1512, y: 0, width: 2560, height: 1415)
        let filledExternal = external

        let stillConnected = LibraryWindowGeometry.resolvedFrame(
            savedFrame: filledExternal,
            screens: [builtIn, external],
            primaryScreen: builtIn
        )
        #expect(stillConnected == filledExternal)

        let disconnected = LibraryWindowGeometry.resolvedFrame(
            savedFrame: filledExternal,
            screens: [builtIn],
            primaryScreen: builtIn
        )
        #expect(disconnected == builtIn)
    }

    @Test("Saved frame smaller than minimum size clamps up to minimum without overflowing screen")
    func minimumSizeClamping() {
        let display = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let tiny = NSRect(x: 200, y: 200, width: 400, height: 300)
        let resolved = LibraryWindowGeometry.resolvedFrame(
            savedFrame: tiny,
            screens: [display],
            primaryScreen: display
        )
        #expect(resolved.size == LibraryWindowGeometry.minimumSize)
        #expect(display.contains(resolved))
    }

    @Test("Full-screen preference round-trips independently of saved normal frame")
    func fullScreenPersistence() throws {
        let suite = "SkillShelfWindowGeometryTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(!LibraryWindowGeometry.loadFullScreen(from: defaults))
        let normalFrame = NSRect(x: 100, y: 120, width: 1400, height: 880)
        LibraryWindowGeometry.saveFrame(normalFrame, to: defaults)
        LibraryWindowGeometry.saveFullScreen(true, to: defaults)

        #expect(LibraryWindowGeometry.loadFullScreen(from: defaults))
        #expect(LibraryWindowGeometry.loadFrame(from: defaults) == normalFrame)

        LibraryWindowGeometry.saveFullScreen(false, to: defaults)
        #expect(!LibraryWindowGeometry.loadFullScreen(from: defaults))
        #expect(LibraryWindowGeometry.loadFrame(from: defaults) == normalFrame)
    }
}
