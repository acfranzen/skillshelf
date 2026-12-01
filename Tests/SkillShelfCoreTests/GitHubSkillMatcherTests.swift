import Foundation
import Testing
@testable import SkillShelfCore

struct GitHubSkillMatcherTests {
    @Test("Content similarity passes exact, evolved, and expanded skills while rejecting unrelated collisions")
    func contentSimilarityGateAndConfidence() {
        let localDoc = """
        ---
        name: playwright-cli
        description: Browser automation helper
        ---
        # Browser Automation with playwright-cli
        Open browser sessions, capture accessibility snapshots, fill forms, click buttons,
        export screenshots, inspect console errors, and extract structured tables cleanly.
        """

        // 1. Exact match -> 99% (or 100% for git remote)
        let exact = GitHubSkillMatcher.computeContentSimilarity(localText: localDoc, remoteText: localDoc)
        #expect(exact.exactMatch)
        #expect(exact.passesMatchGate)
        #expect(GitHubSkillMatcher.confidenceScore(similarity: exact, method: .claudeMarketplace, slugMatchesFolder: true) == 99)
        #expect(GitHubSkillMatcher.confidenceScore(similarity: exact, method: .gitRemote, slugMatchesFolder: true) == 100)

        // 2. Expanded upstream doc (same core instructions + lots of new sections) -> high overlap, passes gate
        let expandedUpstream = localDoc + """
        ## Advanced Tracing & Network Mocking
        Configure route interception, HAR recording, mobile viewport emulation, geolocation overrides,
        websocket inspection, PDF printing, video capture, storage state persistence, and parallel
        browser contexts for deterministic end-to-end verification across chromium, webkit, and firefox.
        """
        let expanded = GitHubSkillMatcher.computeContentSimilarity(localText: localDoc, remoteText: expandedUpstream)
        #expect(!expanded.exactMatch)
        #expect(expanded.overlap >= 0.90)
        #expect(expanded.passesMatchGate)
        let expandedConfidence = GitHubSkillMatcher.confidenceScore(
            similarity: expanded,
            method: .skillsShContent,
            slugMatchesFolder: true
        )
        #expect(expandedConfidence >= 70 && expandedConfidence <= 97)

        // 3. Unrelated custom skill sharing only the slug -> rejected!
        let unrelatedDoc = """
        ---
        name: data-manager
        description: Manage Phaser scene data and game state
        ---
        # Phaser Data Manager
        Store sprite health, tilemap coordinates, arcade physics collisions, audio channels,
        and WebGL shader uniforms inside the scene registry.
        """
        let collision = GitHubSkillMatcher.computeContentSimilarity(localText: localDoc, remoteText: unrelatedDoc)
        #expect(!collision.passesMatchGate)
    }

    @Test("Canonical path selector prefers skills/<slug>/SKILL.md over hidden tool mirrors")
    func canonicalSkillPathPriority() {
        let paths = [
            ".cursor/skills/i-have-adhd/SKILL.md",
            ".agent/skills/i-have-adhd/SKILL.md",
            "skills/i-have-adhd/SKILL.md",
            "README.md"
        ]
        #expect(GitHubSkillMatcher.locateBestSkillPath(in: paths, slug: "i-have-adhd") == "skills/i-have-adhd/SKILL.md")

        // Explicit subpath override from /tree/main/... URL wins
        #expect(
            GitHubSkillMatcher.locateBestSkillPath(
                in: paths,
                slug: "i-have-adhd",
                preferredSubpath: ".cursor/skills/i-have-adhd"
            ) == ".cursor/skills/i-have-adhd/SKILL.md"
        )
    }

    @Test("Normalizes GitHub repo slugs and parses /tree/ subpaths")
    func normalizeAndParseGitHubInputs() {
        #expect(SkillsShClient.normalizeGitHubRepoSlug("ayghri/i-have-adhd") == "ayghri/i-have-adhd")
        #expect(SkillsShClient.normalizeGitHubRepoSlug("https://github.com/ayghri/i-have-adhd.git") == "ayghri/i-have-adhd")
        #expect(SkillsShClient.normalizeGitHubRepoSlug("git@github.com:ayghri/i-have-adhd.git") == "ayghri/i-have-adhd")
        #expect(SkillsShClient.normalizeGitHubRepoSlug("https://gitlab.com/foo/bar") == nil)

        let parsed = SkillsShClient.parseGitHubInput("https://github.com/ayghri/i-have-adhd/tree/main/skills/i-have-adhd")
        #expect(parsed?.repo == "ayghri/i-have-adhd")
        #expect(parsed?.subpath == "skills/i-have-adhd")
    }

    @Test("Detects Claude marketplace skill offline + verifies content + finds siblings + respects dismissals")
    func claudeMarketplaceMatchSiblingsAndDismissal() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-ghmatch-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)

        // Create local plain Codex copy of i-have-adhd (matching both SKILL.md and agents/helper.md)
        let codexSkill = root.appendingPathComponent(".codex/skills/i-have-adhd")
        try fm.createDirectory(at: codexSkill.appendingPathComponent("agents"), withIntermediateDirectories: true)
        try GitHubMatchFixtureProtocol.adhdSkillMarkdown.write(
            to: codexSkill.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        try "# Helper agent\n".write(
            to: codexSkill.appendingPathComponent("agents/helper.md"),
            atomically: true,
            encoding: .utf8
        )

        // Create Claude plugin known_marketplaces.json pointing to ayghri/i-have-adhd
        let claudePlugins = root.appendingPathComponent(".claude/plugins")
        try fm.createDirectory(at: claudePlugins, withIntermediateDirectories: true)
        let knownJson = """
        {
          "i-have-adhd": {
            "source": { "source": "github", "repo": "ayghri/i-have-adhd" }
          }
        }
        """
        try knownJson.write(to: claudePlugins.appendingPathComponent("known_marketplaces.json"), atomically: true, encoding: .utf8)
        let cacheVariant = claudePlugins.appendingPathComponent("cache/i-have-adhd/i-have-adhd/0.3.0/skills/i-have-adhd")
        try fm.createDirectory(at: cacheVariant, withIntermediateDirectories: true)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubMatchFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let matcher = GitHubSkillMatcher(store: store, session: session)
        let candidate = await matcher.findBestMatch(
            slug: "i-have-adhd",
            skillDir: codexSkill.path,
            variantDirs: [cacheVariant.path],
            dismissedRepos: [],
            otherUnlinkedSlugs: ["adhd-focus-helper", "unrelated-skill"]
        )

        #expect(candidate?.repo == "ayghri/i-have-adhd")
        #expect(candidate?.skillPath == "skills/i-have-adhd/SKILL.md")
        #expect(candidate?.exactMatch == true)
        #expect(candidate?.confidence == 99)
        #expect(candidate?.method == .claudeMarketplace)
        #expect(candidate?.treeHash == "adhd-tree-v2")
        #expect(candidate?.siblings.map(\.slug) == ["adhd-focus-helper"])

        // Dismissed repo must not be suggested again
        let dismissed = await matcher.findBestMatch(
            slug: "i-have-adhd",
            skillDir: codexSkill.path,
            variantDirs: [cacheVariant.path],
            dismissedRepos: ["ayghri/i-have-adhd"],
            otherUnlinkedSlugs: []
        )
        #expect(dismissed == nil)
    }

    @Test("GitHub-linked skills support update check, What Changed diff, 1-click update, fork, and unlink without touching .skill-lock.json")
    func githubLinkedSkillFullLifecycle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-ghlifecycle-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)

        let skillDir = root.appendingPathComponent(".codex/skills/i-have-adhd")
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        let olderLocalMarkdown = GitHubMatchFixtureProtocol.adhdSkillMarkdown + "\nOld local line.\n"
        try olderLocalMarkdown.write(
            to: skillDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let versionStore = SkillVersionStore(store: store)
        let linkedSummary = try versionStore.linkToGitHub(
            slug: "i-have-adhd",
            repo: "ayghri/i-have-adhd",
            skillPath: "skills/i-have-adhd/SKILL.md",
            treeHash: "adhd-tree-v2",
            exactMatch: false,
            skillDir: skillDir.path
        )
        #expect(linkedSummary.provenance.kind == .github)
        #expect(linkedSummary.isGitHubTracked)
        #expect(linkedSummary.isUpstreamTracked)
        #expect(linkedSummary.state == .updateAvailable)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubMatchFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = SkillsShClient(store: store, session: session)

        // 1. Update check discovers .github skill even with no .skill-lock.json
        let report = await client.checkForUpdatesReport()
        #expect(report.results.count == 1)
        #expect(report.results.first?.slug == "i-have-adhd")
        #expect(report.results.first?.updateAvailable == true)
        #expect(report.results.first?.upstreamHash == "adhd-tree-v2")

        // 2. What Changed diff works for .github skill
        let diff = try await client.fetchUpstreamDiff(for: "i-have-adhd", skillDir: skillDir.path)
        #expect(diff.fileB.contains("ayghri/i-have-adhd"))
        #expect(diff.deletions > 0 || diff.additions > 0)

        // 3. Upstream commit history works for .github skill
        let commits = try await client.fetchUpstreamHistory(for: "i-have-adhd", limit: 5)
        #expect(commits.count == 1)
        #expect(commits.first?.message == "Refine ADHD action framing")

        // 4. 1-click Update pulls remote files, stays .github, marks clean, never creates .skill-lock.json
        let updatedSummary = try await client.updateSkill(slug: "i-have-adhd", skillDir: skillDir.path)
        #expect(updatedSummary.provenance.kind == .github)
        #expect(updatedSummary.state == .clean)
        #expect(updatedSummary.statusBadgeText.contains("GitHub"))
        #expect(!fm.fileExists(atPath: client.globalLockfilePath))
        let updatedDiskText = try String(contentsOf: skillDir.appendingPathComponent("SKILL.md"), encoding: .utf8)
        #expect(updatedDiskText == GitHubMatchFixtureProtocol.adhdSkillMarkdown)
        #expect(fm.fileExists(atPath: skillDir.appendingPathComponent("agents/helper.md").path))

        // 5. Forking preserves .github provenance + sets isForked
        let forkedRecord = try versionStore.forkFromSkillsSh(slug: "i-have-adhd", skillDir: skillDir.path)
        #expect(forkedRecord.note?.contains("GitHub") == true)
        let forkedSummary = versionStore.status(for: "i-have-adhd", skillDir: skillDir.path)
        #expect(forkedSummary.provenance.kind == .github)
        #expect(forkedSummary.isForkedFromSkillsSh)

        // 6. Unlinking returns to .local and records dismissed repo (preserved across ensureBaselines)
        let unlinked = try versionStore.unlinkGitHub(slug: "i-have-adhd", skillDir: skillDir.path)
        #expect(unlinked.provenance.kind == .local)
        #expect(unlinked.provenance.dismissedSourceRefs?.contains("ayghri/i-have-adhd") == true)

        let scannedSkill = Skill(
            id: "codex:i-have-adhd",
            name: "I Have Adhd",
            slug: "i-have-adhd",
            description: "ADHD skill",
            prompt: "",
            realPath: skillDir.path,
            store: SkillStore(key: "codex", label: "Codex folder", path: skillDir.deletingLastPathComponent().path, appKey: "codex"),
            updatedAt: PathUtils.isoTimestamp(),
            fileCount: 1,
            sizeBytes: 120,
            apps: []
        )
        _ = versionStore.ensureBaselines(for: [scannedSkill])
        let afterBaseline = versionStore.status(for: "i-have-adhd", skillDir: skillDir.path)
        #expect(afterBaseline.provenance.dismissedSourceRefs?.contains("ayghri/i-have-adhd") == true)
    }

    @Test("Prefers plugin.json repository and canonical high-install repo over low-install stale mirrors; enforces 50-star/non-fork gate and skips built-in harness skills")
    func canonicalRepoBeatsStaleMirrorAndSkipsBuiltIns() async throws {
        #expect(GitHubSkillMatcher.isBuiltInHarnessSkill(
            realPath: "/Users/test/.gemini/antigravity/builtin/skills/agy-customizations",
            storeKey: "antigravity:builtin"
        ))
        #expect(GitHubSkillMatcher.isBuiltInHarnessSkill(
            realPath: "/Users/test/.cursor/skills-cursor/update-cursor-settings",
            storeKey: "cursor"
        ))
        #expect(!GitHubSkillMatcher.isBuiltInHarnessSkill(
            realPath: "/Users/test/.codex/skills/i-have-adhd",
            storeKey: "codex"
        ))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-canonical-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)

        // 1. Plugin with parent2/plugin.json declaring ChromeDevTools/chrome-devtools-mcp
        let pluginRoot = root.appendingPathComponent(".gemini/config/plugins/chrome-devtools-plugin")
        let skillDir = pluginRoot.appendingPathComponent("skills/a11y-debugging")
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try MirrorConflictFixtureProtocol.localA11yMarkdown.write(
            to: skillDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        try """
        {
          "name": "chrome-devtools-plugin",
          "repository": "https://github.com/ChromeDevTools/chrome-devtools-mcp"
        }
        """.write(to: pluginRoot.appendingPathComponent("plugin.json"), atomically: true, encoding: .utf8)

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MirrorConflictFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let matcher = GitHubSkillMatcher(store: store, session: session)
        let manifestHit = await matcher.findBestMatch(slug: "a11y-debugging", skillDir: skillDir.path)
        #expect(manifestHit?.repo == "ChromeDevTools/chrome-devtools-mcp")

        // 2. Even WITHOUT plugin.json, canonical 60k-star repo beats 3-star stale mirror
        let plainDir = root.appendingPathComponent(".codex/skills/a11y-debugging")
        try fm.createDirectory(at: plainDir, withIntermediateDirectories: true)
        try MirrorConflictFixtureProtocol.localA11yMarkdown.write(
            to: plainDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let searchHit = await matcher.findBestMatch(slug: "a11y-debugging", skillDir: plainDir.path)
        #expect(searchHit?.repo == "chromedevtools/chrome-devtools-mcp")
        #expect(searchHit?.stars == 60071)

        // 3. Remote-only repo with <50 stars or fork=true is rejected even with exact SKILL.md match
        let lowStarDir = root.appendingPathComponent(".codex/skills/cursor-only-skill")
        try fm.createDirectory(at: lowStarDir, withIntermediateDirectories: true)
        try MirrorConflictFixtureProtocol.localA11yMarkdown.write(
            to: lowStarDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let rejectedHit = await matcher.findBestMatch(slug: "cursor-only-skill", skillDir: lowStarDir.path)
        #expect(rejectedHit == nil)
    }

    @Test("Propagates rate limits from raw SKILL.md fetch and GitHub repo search instead of returning noMatch")
    func rateLimitOnRawMarkdownAndSearchDoesNotBecomeNoMatch() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-ratelimit-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)

        let skillDir = root.appendingPathComponent(".codex/skills/rate-limited-raw")
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        try MirrorConflictFixtureProtocol.localA11yMarkdown.write(
            to: skillDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RateLimitFixtureProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let matcher = GitHubSkillMatcher(store: store, session: session)

        // 1. Tree succeeds, raw SKILL.md returns HTTP 429 -> must report .rateLimited
        let rawOutcome = await matcher.findBestMatchOutcome(
            slug: "rate-limited-raw",
            skillDir: skillDir.path,
            includeGitHubRepoSearch: false
        )
        #expect(rawOutcome == .rateLimited)

        // 2. skills.sh returns empty, GitHub repo search returns HTTP 429 -> must report .rateLimited
        let searchDir = root.appendingPathComponent(".codex/skills/rate-limited-search")
        try fm.createDirectory(at: searchDir, withIntermediateDirectories: true)
        try MirrorConflictFixtureProtocol.localA11yMarkdown.write(
            to: searchDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let searchOutcome = await matcher.findBestMatchOutcome(
            slug: "rate-limited-search",
            skillDir: searchDir.path,
            includeGitHubRepoSearch: true
        )
        #expect(searchOutcome == .rateLimited)
    }

    @Test("Linking and unlinking GitHub preserves saved local versions and both remain restorable")
    func linkAndUnlinkPreservesSavedLocalVersions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-preserve-versions-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let store = ShelfStore(userHome: root.path, skillemetryHome: root.appendingPathComponent(".skillemetry").path)
        let versionStore = SkillVersionStore(store: store)

        let skillDir = root.appendingPathComponent(".agents/skills/my-skill")
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)
        let skillMd = skillDir.appendingPathComponent("SKILL.md")

        let v1Content = """
        ---
        name: my-skill
        description: First saved version
        ---
        # My Skill
        Original v1 instructions.
        """
        try v1Content.write(to: skillMd, atomically: true, encoding: .utf8)
        let v1 = try versionStore.publish(slug: "my-skill", skillDir: skillDir.path, note: "Initial v1")
        #expect(v1.label == "v1")

        let v2Content = """
        ---
        name: my-skill
        description: Second saved version
        ---
        # My Skill
        Updated v2 instructions with extra detail.
        """
        try v2Content.write(to: skillMd, atomically: true, encoding: .utf8)
        let v2 = try versionStore.publish(slug: "my-skill", skillDir: skillDir.path, note: "Second v2")
        #expect(v2.label == "v2")

        // Link to GitHub (changes upstream provenance only — must not erase v1/v2)
        let linked = try versionStore.linkToGitHub(
            slug: "my-skill",
            repo: "acme/my-skill",
            skillPath: "skills/my-skill/SKILL.md",
            treeHash: "remote-tree-sha",
            exactMatch: false,
            skillDir: skillDir.path
        )
        #expect(linked.provenance.kind == .github)

        // Unlink from GitHub -> both v1 and v2 must reappear and remain restorable
        let unlinked = try versionStore.unlinkGitHub(slug: "my-skill", skillDir: skillDir.path)
        #expect(unlinked.provenance.kind == .local)
        #expect(unlinked.history.map(\.label) == ["v2", "v1"])

        try versionStore.restore(slug: "my-skill", versionQuery: "v1", skillDir: skillDir.path)
        let restoredV1 = try String(contentsOf: skillMd, encoding: .utf8)
        #expect(restoredV1.contains("Original v1 instructions."))

        try versionStore.restore(slug: "my-skill", versionQuery: "v2", skillDir: skillDir.path)
        let restoredV2 = try String(contentsOf: skillMd, encoding: .utf8)
        #expect(restoredV2.contains("Updated v2 instructions with extra detail."))
    }

    @Test("Identical SKILL.md with missing or changed sibling folder files is not marked exactMatch")
    func folderTreeMismatchDisablesExactMatch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-folder-exact-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        let skillDir = root.appendingPathComponent("i-have-adhd")
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        let skillMdData = Data(GitHubMatchFixtureProtocol.adhdSkillMarkdown.utf8)
        let helperData = Data("# Helper agent v2\n".utf8)
        try skillMdData.write(to: skillDir.appendingPathComponent("SKILL.md"))

        let snapshot = SkillsShClient.RepoTreeSnapshot(
            treeHashes: ["skills/i-have-adhd": "tree-sha"],
            blobPaths: [
                "skills/i-have-adhd/SKILL.md",
                "skills/i-have-adhd/agents/helper.md"
            ],
            blobHashes: [
                "skills/i-have-adhd/SKILL.md": GitHubSkillMatcher.gitBlobSha1Hex(for: skillMdData),
                "skills/i-have-adhd/agents/helper.md": GitHubSkillMatcher.gitBlobSha1Hex(for: helperData)
            ]
        )

        // Missing agents/helper.md locally -> false
        #expect(!GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: skillDir.path,
            remoteFolder: "skills/i-have-adhd",
            snapshot: snapshot
        ))

        // Different bytes in agents/helper.md locally -> false
        try fm.createDirectory(at: skillDir.appendingPathComponent("agents"), withIntermediateDirectories: true)
        try Data("# Older helper agent\n".utf8).write(to: skillDir.appendingPathComponent("agents/helper.md"))
        #expect(!GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: skillDir.path,
            remoteFolder: "skills/i-have-adhd",
            snapshot: snapshot
        ))

        // Exact matching bytes across all folder files -> true
        try helperData.write(to: skillDir.appendingPathComponent("agents/helper.md"))
        #expect(GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: skillDir.path,
            remoteFolder: "skills/i-have-adhd",
            snapshot: snapshot
        ))

        // Local ignored paths (.env, .venv/) do not break exact match
        try Data("SECRET=1\n".utf8).write(to: skillDir.appendingPathComponent(".env"))
        try fm.createDirectory(at: skillDir.appendingPathComponent(".venv/bin"), withIntermediateDirectories: true)
        try Data("bin".utf8).write(to: skillDir.appendingPathComponent(".venv/bin/python"))
        #expect(GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: skillDir.path,
            remoteFolder: "skills/i-have-adhd",
            snapshot: snapshot
        ))

        // Real skill files inside folders like `tasks/` or `logs/` are NOT ignored
        try fm.createDirectory(at: skillDir.appendingPathComponent("tasks"), withIntermediateDirectories: true)
        try Data("# Local task file\n".utf8).write(to: skillDir.appendingPathComponent("tasks/checklist.md"))
        #expect(!GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: skillDir.path,
            remoteFolder: "skills/i-have-adhd",
            snapshot: snapshot
        ))

        // Root-level SKILL.md repo ignores repo-root metadata (README.md, LICENSE, .github/)
        let rootSkillDir = root.appendingPathComponent("root-skill")
        try fm.createDirectory(at: rootSkillDir, withIntermediateDirectories: true)
        try skillMdData.write(to: rootSkillDir.appendingPathComponent("SKILL.md"))
        let rootSnapshot = SkillsShClient.RepoTreeSnapshot(
            treeHashes: ["__ROOT__": "root-sha"],
            blobPaths: ["SKILL.md", "README.md", "LICENSE", ".github/workflows/ci.yml", ".gitignore"],
            blobHashes: ["SKILL.md": GitHubSkillMatcher.gitBlobSha1Hex(for: skillMdData)]
        )
        #expect(GitHubSkillMatcher.folderMatchesRemoteTree(
            localDir: rootSkillDir.path,
            remoteFolder: "",
            snapshot: rootSnapshot
        ))
    }
}

private final class RateLimitFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let host = url.host ?? ""
        let path = url.path
        let query = url.query ?? ""

        let status: Int
        let body: Data
        if host == "skills.sh" && path == "/api/search" && query.contains("rate-limited-raw") {
            status = 200
            body = Data("""
            {"query":"rate-limited-raw","skills":[{"id":"acme/skills/rate-limited-raw","source":"acme/skills","skillId":"rate-limited-raw","name":"rate-limited-raw","installs":200}]}
            """.utf8)
        } else if host == "skills.sh" && path == "/api/search" {
            status = 200
            body = Data(#"{"query":"rate-limited-search","skills":[]}"#.utf8)
        } else if host == "api.github.com" && path == "/repos/acme/skills" {
            status = 200
            body = Data(#"{"stargazers_count":250,"fork":false}"#.utf8)
        } else if host == "api.github.com" && path == "/repos/acme/skills/git/trees/HEAD" {
            status = 200
            body = Data(#"{"sha":"root","tree":[{"path":"skills/rate-limited-raw/SKILL.md","type":"blob","sha":"b1"}]}"#.utf8)
        } else if host == "raw.githubusercontent.com" && path == "/acme/skills/HEAD/skills/rate-limited-raw/SKILL.md" {
            status = 429
            body = Data("rate limited".utf8)
        } else if host == "api.github.com" && path == "/search/repositories" {
            status = 429
            body = Data("rate limited".utf8)
        } else {
            status = 404
            body = Data("{}".utf8)
        }

        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class MirrorConflictFixtureProtocol: URLProtocol, @unchecked Sendable {
    static let localA11yMarkdown = """
    ---
    name: a11y-debugging
    description: Uses Chrome DevTools MCP for accessibility debugging.
    ---
    # Accessibility Debugging
    Audit semantic HTML, ARIA labels, focus rings, keyboard navigation, tap targets,
    and WCAG color contrast ratios using Chrome DevTools snapshots.
    """

    static let newerOfficialMarkdown = localA11yMarkdown + "\nAdded automated lighthouse contrast checks.\n"

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let host = url.host ?? ""
        let path = url.path
        let query = url.query ?? ""

        let status: Int
        let body: Data
        if host == "skills.sh" && path == "/api/search" && query.contains("cursor-only-skill") {
            status = 200
            body = Data("""
            {
              "query": "cursor-only-skill",
              "skills": [
                {"id": "pmarashian/cursor-agent-skills/cursor-only-skill", "source": "pmarashian/cursor-agent-skills", "skillId": "cursor-only-skill", "name": "cursor-only-skill", "installs": 12},
                {"id": "forker/high-star-fork/cursor-only-skill", "source": "forker/high-star-fork", "skillId": "cursor-only-skill", "name": "cursor-only-skill", "installs": 500}
              ]
            }
            """.utf8)
        } else if host == "skills.sh" && path == "/api/search" {
            status = 200
            body = Data("""
            {
              "query": "a11y-debugging",
              "skills": [
                {"id": "chromedevtools/chrome-devtools-mcp/a11y-debugging", "source": "chromedevtools/chrome-devtools-mcp", "skillId": "a11y-debugging", "name": "a11y-debugging", "installs": 4518},
                {"id": "gsmlg-dev/code-agent/a11y-debugging", "source": "gsmlg-dev/code-agent", "skillId": "a11y-debugging", "name": "a11y-debugging", "installs": 36},
                {"id": "asgeirtj/system_prompts_leaks/a11y-debugging", "source": "asgeirtj/system_prompts_leaks", "skillId": "a11y-debugging", "name": "a11y-debugging", "installs": 15}
              ]
            }
            """.utf8)
        } else if host == "api.github.com" && path.lowercased() == "/repos/chromedevtools/chrome-devtools-mcp" {
            status = 200
            body = Data(#"{"stargazers_count": 60071, "fork": false}"#.utf8)
        } else if host == "api.github.com" && path.lowercased() == "/repos/gsmlg-dev/code-agent" {
            status = 200
            body = Data(#"{"stargazers_count": 3, "fork": false}"#.utf8)
        } else if host == "api.github.com" && path.lowercased() == "/repos/pmarashian/cursor-agent-skills" {
            status = 200
            body = Data(#"{"stargazers_count": 3, "fork": false}"#.utf8)
        } else if host == "api.github.com" && path.lowercased() == "/repos/forker/high-star-fork" {
            status = 200
            body = Data(#"{"stargazers_count": 500, "fork": true}"#.utf8)
        } else if host == "api.github.com" && path.lowercased() == "/repos/chromedevtools/chrome-devtools-mcp/git/trees/head" {
            status = 200
            body = Data("""
            {
              "sha": "chrome-root",
              "tree": [
                {"path": "skills/a11y-debugging", "type": "tree", "sha": "chrome-a11y-v2"},
                {"path": "skills/a11y-debugging/SKILL.md", "type": "blob", "sha": "b1"}
              ]
            }
            """.utf8)
        } else if host == "raw.githubusercontent.com" && path.lowercased() == "/chromedevtools/chrome-devtools-mcp/head/skills/a11y-debugging/skill.md" {
            status = 200
            body = Data(Self.newerOfficialMarkdown.utf8)
        } else if host == "api.github.com" && path == "/repos/gsmlg-dev/code-agent/git/trees/HEAD" {
            status = 200
            body = Data("""
            {
              "sha": "mirror-root",
              "tree": [
                {"path": "plugins/chrome-devtools/skills/a11y-debugging", "type": "tree", "sha": "mirror-a11y"},
                {"path": "plugins/chrome-devtools/skills/a11y-debugging/SKILL.md", "type": "blob", "sha": "b2"}
              ]
            }
            """.utf8)
        } else if host == "raw.githubusercontent.com" && path == "/gsmlg-dev/code-agent/HEAD/plugins/chrome-devtools/skills/a11y-debugging/SKILL.md" {
            status = 200
            body = Data(Self.localA11yMarkdown.utf8)
        } else {
            status = 404
            body = Data("{}".utf8)
        }

        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class GitHubMatchFixtureProtocol: URLProtocol, @unchecked Sendable {
    static let adhdSkillMarkdown = """
    ---
    name: i-have-adhd
    description: Shape every response for a reader with ADHD.
    ---
    # i-have-adhd
    Lead with the next action, number multi-step work, restate state across turns,
    suppress tangents, give specific time estimates, make wins visible, and cut all preamble.
    """

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let path = url.path
        let host = url.host ?? ""

        let status: Int
        let body: Data

        if host == "api.github.com" && path == "/repos/ayghri/i-have-adhd/git/trees/HEAD" {
            status = 200
            body = Data("""
            {
              "sha": "root-sha",
              "tree": [
                {"path": ".cursor/skills/i-have-adhd", "type": "tree", "sha": "cursor-sha"},
                {"path": ".cursor/skills/i-have-adhd/SKILL.md", "type": "blob", "sha": "b1"},
                {"path": "skills/i-have-adhd", "type": "tree", "sha": "adhd-tree-v2"},
                {"path": "skills/i-have-adhd/SKILL.md", "type": "blob", "sha": "b2"},
                {"path": "skills/i-have-adhd/agents/helper.md", "type": "blob", "sha": "b3"},
                {"path": "skills/adhd-focus-helper", "type": "tree", "sha": "sib-tree-v1"},
                {"path": "skills/adhd-focus-helper/SKILL.md", "type": "blob", "sha": "b4"}
              ]
            }
            """.utf8)
        } else if host == "api.github.com" && path == "/repos/ayghri/i-have-adhd/commits" {
            status = 200
            body = Data("""
            [
              {
                "sha": "abc123456789",
                "html_url": "https://github.com/ayghri/i-have-adhd/commit/abc123456789",
                "commit": {
                  "message": "Refine ADHD action framing\\n\\nDetailed body",
                  "author": { "name": "ayghri", "date": "2026-10-14T12:00:00Z" }
                }
              }
            ]
            """.utf8)
        } else if host == "raw.githubusercontent.com" && path == "/ayghri/i-have-adhd/HEAD/skills/i-have-adhd/SKILL.md" {
            status = 200
            body = Data(Self.adhdSkillMarkdown.utf8)
        } else if host == "raw.githubusercontent.com" && path == "/ayghri/i-have-adhd/HEAD/skills/i-have-adhd/agents/helper.md" {
            status = 200
            body = Data("# Helper agent\n".utf8)
        } else {
            status = 404
            body = Data("{}".utf8)
        }

        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
