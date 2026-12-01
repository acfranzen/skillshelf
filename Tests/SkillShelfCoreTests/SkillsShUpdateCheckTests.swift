import Foundation
import Testing
@testable import SkillShelfCore

struct SkillsShUpdateCheckTests {
    @Test("Reports partial failures and preserves provenance for unchecked skills")
    func partialUpdateCheck() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-update-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubTreeFixture.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = SkillsShClient(store: store, session: session)
        let lock = SkillsShLockFile(skills: [
            "current": SkillsShLockEntry(source: "example/available", skillFolderHash: "root"),
            "update": SkillsShLockEntry(
                source: "example/available", skillPath: "skills/update/SKILL.md", skillFolderHash: "installed"
            ),
            "missing": SkillsShLockEntry(
                source: "example/available", skillPath: "skills/missing/SKILL.md", skillFolderHash: "installed"
            ),
            "unavailable": SkillsShLockEntry(source: "example/unavailable", skillFolderHash: "installed"),
            "invalid": SkillsShLockEntry(source: "no-repository", skillFolderHash: "installed")
        ])
        try ZipArchiveWriter.writeDataAtomically(JSONEncoder().encode(lock), to: client.globalLockfilePath)
        let versions = SkillVersionStore(store: store)
        let previous = SkillVersionHistory(
            slug: "missing", provenance: SkillProvenance(upstreamHash: "last-success", checkedAt: "previous-check")
        )
        try versions.saveIndex(VersionIndexFile(skills: ["missing": previous]))

        let report = await client.checkForUpdatesReport()

        #expect(report.results.map(\.slug) == ["current", "update"])
        #expect(report.results.map(\.updateAvailable) == [false, true])
        #expect(report.failedSkillCount == 3)
        #expect(report.persistenceError == nil)
        let index = versions.loadIndex()
        #expect(index.skills["missing"] == previous)
        #expect(index.skills["update"]?.provenance.upstreamHash == "new-folder")
        #expect(index.skills["unavailable"] == nil)

        let failedOnly = await client.checkForUpdatesReport(slugs: ["UNAVAILABLE"])
        #expect(failedOnly.results.isEmpty)
        #expect(failedOnly.failedSkillCount == 1)
    }

    @Test("Searches skills.sh catalog, previews multi-file skill, and installs with lockfile preservation and harness symlinks")
    func catalogSearchPreviewAndInstall() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-catalog-test-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = SkillsShClient(store: store, session: session, githubTokenOverride: "test-gh-token")
        CatalogFixtureProtocol.resetRecordedAuthHeaders()

        // Seed an existing lockfile with extra unknown fields that MUST be preserved
        let existingLock = """
        {
          "version": 3,
          "customTopKey": "keep-me",
          "skills": {
            "existing-skill": {
              "source": "acme/existing",
              "skillFolderHash": "abc123",
              "ref": "main",
              "installMode": "symlink"
            }
          }
        }
        """
        try FileManager.default.createDirectory(
            atPath: (client.globalLockfilePath as NSString).deletingLastPathComponent,
            withIntermediateDirectories: true
        )
        try Data(existingLock.utf8).write(to: URL(fileURLWithPath: client.globalLockfilePath))

        // 1. Search
        let search = try await client.searchCatalog(query: "swift", limit: 10)
        #expect(search.skills.count == 1)
        let catalogSkill = try #require(search.skills.first)
        #expect(catalogSkill.skillId == "swift-pro")
        #expect(catalogSkill.githubRepoSlug == "example/swift-skills")
        #expect(catalogSkill.formattedInstalls == "42.5K")

        // 2. Preview
        let preview = try await client.fetchCatalogSkillPreview(for: catalogSkill)
        #expect(preview.skillPath == "skills/swift-pro/SKILL.md")
        #expect(preview.folderPath == "skills/swift-pro")
        #expect(preview.folderHash == "tree-sha-swift-pro")
        #expect(preview.declaredName == "Swift Pro")
        #expect(preview.description == "Write modern Swift 6 code.")
        #expect(preview.declaredVersion == "1.2.0")
        #expect(preview.files == ["SKILL.md", "scripts/check.sh"])
        #expect(preview.markdownBody.contains("# Swift Pro"))

        // 3. Install into ~/.agents/skills + link into claude
        let result = try await client.installCatalogSkill(
            catalogSkill,
            preview: preview,
            linkHarnesses: ["claude", "cursor"]
        )
        #expect(result.slug == "swift-pro")
        #expect(!result.usedNpxFallback)
        #expect(result.linkedHarnesses.contains("claude"))
        #expect(result.linkedHarnesses.contains("cursor"))
        #expect(result.versionSummary.state == .clean)
        #expect(result.versionSummary.isManagedBySkillsSh)
        #expect(result.versionSummary.provenance.sourceRef == "example/swift-skills")

        let fm = FileManager.default
        let installedSkillMd = "\(root.path)/.agents/skills/swift-pro/SKILL.md"
        let installedScript = "\(root.path)/.agents/skills/swift-pro/scripts/check.sh"
        #expect(fm.fileExists(atPath: installedSkillMd))
        #expect(fm.fileExists(atPath: installedScript))

        // Symlink created for Claude Code
        let claudeLink = "\(root.path)/.claude/skills/swift-pro"
        #expect(ShelfStore.isSymbolicLink(atPath: claudeLink))
        #expect(try fm.destinationOfSymbolicLink(atPath: claudeLink) == "\(root.path)/.agents/skills/swift-pro")

        // Lockfile preserved unknown keys on top level and on existing-skill while adding swift-pro
        let lockData = try Data(contentsOf: URL(fileURLWithPath: client.globalLockfilePath))
        let lockJson = try #require(try JSONSerialization.jsonObject(with: lockData) as? [String: Any])
        #expect(lockJson["customTopKey"] as? String == "keep-me")
        let skillsDict = try #require(lockJson["skills"] as? [String: Any])
        let existingEntry = try #require(skillsDict["existing-skill"] as? [String: Any])
        #expect(existingEntry["ref"] as? String == "main")
        #expect(existingEntry["installMode"] as? String == "symlink")
        let installedEntry = try #require(skillsDict["swift-pro"] as? [String: Any])
        #expect(installedEntry["source"] as? String == "example/swift-skills")
        #expect(installedEntry["skillPath"] as? String == "skills/swift-pro/SKILL.md")
        #expect(installedEntry["skillFolderHash"] as? String == "tree-sha-swift-pro")
        #expect(catalogSkill.canonicalUrl?.absoluteString == "https://skills.sh/example/swift-skills/swift-pro")

        // 4. Well-known domain skill uses /site/ URL, previews SKILL.md + author/license, and installs natively
        let wellKnownSkill = SkillsShCatalogSkill(
            id: "uizze.sh/ui-taste",
            source: "uizze.sh",
            skillId: "ui-taste",
            name: "ui-taste",
            installs: 1_200_000
        )
        #expect(wellKnownSkill.githubRepoSlug == nil)
        #expect(wellKnownSkill.wellKnownDomain == "uizze.sh")
        #expect(wellKnownSkill.canonicalUrl?.absoluteString == "https://skills.sh/site/uizze.sh/ui-taste")

        let wellKnownPreview = try await client.fetchCatalogSkillPreview(for: wellKnownSkill)
        #expect(wellKnownPreview.author == "UIZZE")
        #expect(wellKnownPreview.license == "Apache-2.0")
        #expect(wellKnownPreview.files == ["SKILL.md", "reference/craft.md"])

        let wkInstall = try await client.installCatalogSkill(wellKnownSkill, preview: wellKnownPreview, linkHarnesses: ["claude"])
        #expect(!wkInstall.usedNpxFallback)
        #expect(fm.fileExists(atPath: "\(root.path)/.agents/skills/ui-taste/SKILL.md"))
        #expect(fm.fileExists(atPath: "\(root.path)/.agents/skills/ui-taste/reference/craft.md"))

        // 5. Security: GITHUB_TOKEN is ONLY sent to GitHub hosts, NEVER to skills.sh or third-party .well-known hosts
        let recordedAuth = CatalogFixtureProtocol.snapshotRecordedAuthHeaders()
        #expect(recordedAuth["api.github.com"] == "Bearer test-gh-token")
        #expect(recordedAuth["raw.githubusercontent.com"] == "Bearer test-gh-token")
        #expect(recordedAuth["skills.sh"] == nil)
        #expect(recordedAuth["uizze.sh"] == nil)
    }
}

private final class CatalogFixtureProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var authByHost: [String: String] = [:]

    static func resetRecordedAuthHeaders() {
        lock.lock()
        authByHost.removeAll()
        lock.unlock()
    }

    static func snapshotRecordedAuthHeaders() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return authByHost
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        if let host = url.host, let auth = request.value(forHTTPHeaderField: "Authorization") {
            Self.lock.lock()
            Self.authByHost[host] = auth
            Self.lock.unlock()
        }
        let status: Int
        let body: String

        switch (url.host, url.path) {
        case ("skills.sh", "/api/search"):
            status = 200
            body = """
            {
              "query": "swift",
              "duration_ms": 120,
              "skills": [
                {
                  "id": "example/swift-skills/swift-pro",
                  "source": "example/swift-skills",
                  "skillId": "swift-pro",
                  "name": "swift-pro",
                  "installs": 42500
                }
              ]
            }
            """
        case ("api.github.com", "/repos/example/swift-skills/git/trees/HEAD"):
            status = 200
            body = """
            {
              "sha": "root-sha",
              "tree": [
                {"path": "skills/swift-pro", "type": "tree", "sha": "tree-sha-swift-pro"},
                {"path": "skills/swift-pro/SKILL.md", "type": "blob", "sha": "blob-1"},
                {"path": "skills/swift-pro/scripts/check.sh", "type": "blob", "sha": "blob-2"}
              ]
            }
            """
        case ("raw.githubusercontent.com", "/example/swift-skills/HEAD/skills/swift-pro/SKILL.md"):
            status = 200
            body = """
            ---
            name: Swift Pro
            description: Write modern Swift 6 code.
            metadata:
              version: "1.2.0"
            ---

            # Swift Pro
            Always prefer strict concurrency.
            """
        case ("raw.githubusercontent.com", "/example/swift-skills/HEAD/skills/swift-pro/scripts/check.sh"):
            status = 200
            body = "#!/bin/sh\necho ok\n"
        case ("uizze.sh", "/.well-known/skills/index.json"):
            status = 200
            body = """
            {
              "skills": [
                {
                  "name": "ui-taste",
                  "description": "Anti-slop UI guidance.",
                  "files": ["reference/craft.md"]
                }
              ]
            }
            """
        case ("uizze.sh", "/.well-known/skills/ui-taste/SKILL.md"):
            status = 200
            body = """
            ---
            name: ui-taste
            description: Anti-slop UI guidance.
            license: Apache-2.0
            metadata:
              version: "0.3.0"
              author: "UIZZE"
            ---

            # UI Taste
            Craft clean interfaces.
            """
        case ("uizze.sh", "/.well-known/skills/ui-taste/reference/craft.md"):
            status = 200
            body = "# Craft\nDetails.\n"
        default:
            status = 404
            body = ""
        }

        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client.urlProtocol(self, didLoad: Data(body.utf8))
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class GitHubTreeFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let isAvailable = url.path == "/repos/example/available/git/trees/HEAD"
        let response = HTTPURLResponse(
            url: url, statusCode: isAvailable ? 200 : 503, httpVersion: "HTTP/1.1", headerFields: nil
        )!
        client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if isAvailable {
            let tree = """
            {"sha":"root","tree":[{"path":"skills/update","type":"tree","sha":"new-folder"}]}
            """
            client.urlProtocol(self, didLoad: Data(tree.utf8))
        }
        client.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
