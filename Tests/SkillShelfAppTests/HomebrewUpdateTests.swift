import Foundation
import XCTest
@testable import SkillShelfApp

final class HomebrewUpdateTests: XCTestCase {
    func testTapMustOfferANewerStableVersion() throws {
        let cask = "cask \"skillshelf\" do\n  version \"1.10.3\"\nend"
        XCTAssertEqual(try HomebrewUpdate.offeredVersion(from: cask, current: "1.9.9"), "1.10.3")
        XCTAssertNil(try HomebrewUpdate.offeredVersion(from: cask, current: "1.10.3"))
        XCTAssertNil(try HomebrewUpdate.offeredVersion(from: cask, current: "2.0.0"))
        for badValue in ["1.3", "1.3.0-beta", "1.03.0", "latest"] {
            XCTAssertThrowsError(try HomebrewUpdate.offeredVersion(from: "version \"\(badValue)\"", current: "1.0.2"))
        }
    }

    func testCurrentTapUpgradesOnlySkillShelfAndRejectsAnUnchangedVersion() throws {
        let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        let casks = temp.appendingPathComponent("tap/Casks")
        try FileManager.default.createDirectory(at: casks, withIntermediateDirectories: true)
        try #"version "1.1.0""#.write(to: casks.appendingPathComponent("skillshelf.rb"), atomically: true, encoding: .utf8)
        let brew = temp.appendingPathComponent("brew")
        let script = #"""
        #!/bin/sh
        cd "$(dirname "$0")" || exit 1
        case "$*" in
          "--repository acfranzen/tap") echo "$PWD/tap" ;;
          "upgrade --cask --appdir=$PWD acfranzen/tap/skillshelf")
            test "$HOMEBREW_NO_AUTO_UPDATE" = 1 && test "$HOMEBREW_NO_UPGRADE_QUIT_CASKS" = 1 || exit 3
            touch upgraded
            ;;
          *) exit 2 ;;
        esac
        """#
        try script.write(to: brew, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: brew.path)
        let updater = HomebrewUpdate(brew: brew, app: temp.appendingPathComponent("SkillShelf.app"), receiptVersion: "1.0.3")
        let log = temp.appendingPathComponent("update.log")
        let contents = updater.app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(fromPropertyList: ["CFBundleShortVersionString": "1.0.3"], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertThrowsError(try updater.installAndVerify(to: "1.1.0", log: log))
        XCTAssertTrue(FileManager.default.fileExists(atPath: temp.appendingPathComponent("upgraded").path))
    }

    func testCustomHomebrewCanBeDiscoveredFromTheLaunchEnvironment() {
        let environment = ["HOMEBREW_PREFIX": "/custom-brew", "PATH": "/usr/bin:/another-prefix/bin:/custom-brew/bin"]
        let paths = HomebrewUpdate.searchPrefixes(environment: environment).map(\.path)
        XCTAssertTrue(paths.contains("/another-prefix"))
        XCTAssertEqual(paths.filter { $0 == "/custom-brew" }.count, 1)
    }

    func testOnlyReceiptedSymlinkDestinationBelongsToHomebrew() throws {
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: temp) }
        let cask = temp.appendingPathComponent("Caskroom/skillshelf")
        let metadata = cask.appendingPathComponent(".metadata")
        let version = cask.appendingPathComponent("1.0.2")
        let bin = temp.appendingPathComponent("bin")
        let installed = temp.appendingPathComponent("Brew Managed/SkillShelf.app")
        let manual = temp.appendingPathComponent("Downloads/SkillShelf.app")
        for dir in [metadata, version, bin, installed, manual] {
            try files.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let brew = bin.appendingPathComponent("brew")
        XCTAssertTrue(files.createFile(atPath: brew.path, contents: Data(), attributes: [.posixPermissions: 0o755]))
        let receipt = metadata.appendingPathComponent("INSTALL_RECEIPT.json")
        func writeReceipt(tap: String, version: String) throws {
            let data = try JSONSerialization.data(withJSONObject: ["source": ["tap": tap, "version": version]])
            try data.write(to: receipt)
        }
        try files.createSymbolicLink(at: version.appendingPathComponent("SkillShelf.app"), withDestinationURL: installed)
        try writeReceipt(tap: "acfranzen/tap", version: "1.0.2")
        XCTAssertEqual(HomebrewUpdate.owner(of: installed, prefixes: [temp])?.receiptVersion, "1.0.2")
        XCTAssertNil(HomebrewUpdate.owner(of: manual, prefixes: [temp]))
        try writeReceipt(tap: "another/tap", version: "1.0.2")
        XCTAssertNil(HomebrewUpdate.owner(of: installed, prefixes: [temp]))
        try writeReceipt(tap: "acfranzen/tap", version: "1.0.3")
        XCTAssertNil(HomebrewUpdate.owner(of: installed, prefixes: [temp]))
    }
}
