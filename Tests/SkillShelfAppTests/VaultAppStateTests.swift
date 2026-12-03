import Foundation
import SkillShelfCore
import Testing
@testable import SkillShelfApp

private final class AppE2EMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
@Suite("SkillVault AppState & Sidebar Filtering", .serialized)
struct VaultAppStateTests {
    @Test("Computes live SkillVault cloud status for legacy, synced, local draft, and team update states")
    func cloudStatusComputation() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vapp-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let client = VaultClient(store: store, tokenStore: InMemoryVaultTokenStore(initialToken: "sv_test"))
        let vault = VaultAppState(store: store, client: client)

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let legacyDir = agentsDir.appendingPathComponent("legacy-skill")
        let syncedDir = agentsDir.appendingPathComponent("realie--blog-writer")
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: syncedDir, withIntermediateDirectories: true)
        try "---\nname: Legacy\n---\n# Legacy\n".write(
            to: legacyDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        try "---\nname: Blog Writer\n---\n# v2\n".write(
            to: syncedDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let (v2Hash, _) = VaultClient.computeCanonicalContentHash(at: syncedDir.path)

        let legacySkill = Skill(
            id: "legacy",
            name: "Legacy",
            slug: "legacy-skill",
            description: "",
            prompt: "",
            realPath: legacyDir.path,
            store: SkillStore(key: "shared", label: "Shared", path: agentsDir.path, category: .shared),
            updatedAt: "2026-12-01T18:00:00.000Z",
            fileCount: 1,
            sizeBytes: 32,
            apps: []
        )
        let syncedSkill = Skill(
            id: "synced",
            name: "Blog Writer",
            slug: "realie--blog-writer",
            description: "",
            prompt: "",
            realPath: syncedDir.path,
            store: SkillStore(key: "shared", label: "Shared", path: agentsDir.path, category: .shared),
            updatedAt: "2026-12-01T18:00:00.000Z",
            fileCount: 1,
            sizeBytes: 32,
            apps: []
        )

        // 1. Un-namespaced legacy skill
        #expect(vault.skillCloudStatus(for: legacySkill) == .localUnsynced)

        // 2. Synced matching hash
        vault.localState.syncedSkills["realie--blog-writer"] = VaultSyncedSkillState(
            vaultId: "realie/blog-writer",
            folderName: "realie--blog-writer",
            versionNumber: 2,
            label: "v2",
            contentHash: v2Hash,
            sourcePack: "realie/marketing"
        )
        #expect(vault.skillCloudStatus(for: syncedSkill) == .synced(namespace: "realie", slug: "blog-writer", label: "v2"))

        // 3. Local edit turns status into localDraft
        try "---\nname: Blog Writer\n---\n# v2 edited locally\n".write(
            to: syncedDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        #expect(vault.skillCloudStatus(for: syncedSkill) == .localDraft(namespace: "realie", slug: "blog-writer", baseLabel: "v2"))

        // 4. Remote lock ahead of local synced version surfaces updateAvailable
        let lockJson = """
        {
          "profile": "default",
          "profileId": "01JPROF",
          "lockRevision": 5,
          "updatedAt": "2026-12-01T18:05:00.000Z",
          "packs": [],
          "skills": [{
            "vaultId": "realie/blog-writer",
            "namespace": "realie",
            "slug": "blog-writer",
            "folderName": "realie--blog-writer",
            "skillId": "01JSK",
            "versionId": "01JVER3",
            "versionNumber": 3,
            "label": "v3",
            "contentHash": "\(String(repeating: "d", count: 64))",
            "gitCommitSha": null,
            "fileCount": 1,
            "sizeBytes": 64,
            "sourcePack": "realie/marketing",
            "downloadUrl": "https://vault.test/archive"
          }]
        }
        """
        vault.profileLock = try JSONDecoder().decode(
            VaultProfileLockResponse.self,
            from: Data(lockJson.utf8)
        )
        #expect(
            vault.skillCloudStatus(for: syncedSkill)
                == .updateAvailable(namespace: "realie", slug: "blog-writer", currentLabel: "v2", remoteLabel: "v3")
        )
        #expect(vault.skillFolderNames(forPack: "realie/marketing") == ["realie--blog-writer"])
    }

    @Test("Rejects deep-link callback when OAuth state does not match")
    func deepLinkStateMismatch() async {
        let store = ShelfStore(userHome: FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-dl-\(UUID().uuidString)").path)
        let vault = VaultAppState(store: store, client: VaultClient(store: store, tokenStore: InMemoryVaultTokenStore()))
        vault.pendingOAuthState = "expected-state"

        let badUrl = URL(string: "skillshelf://auth?code=svc_abc&state=wrong-state")!
        let handled = await vault.handleDeepLink(badUrl)
        #expect(handled == false)
        #expect(vault.lastError?.contains("mismatch") == true)
    }

    @Test("Handles skillshelf://pack invite deep links and setup banner dismissal")
    func packInviteDeepLinkAndBannerDismissal() async {
        let tempHome = FileManager.default.temporaryDirectory.appendingPathComponent("skillshelf-pack-dl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempHome) }
        let store = ShelfStore(userHome: tempHome.path)
        let vault = VaultAppState(store: store, client: VaultClient(store: store, tokenStore: InMemoryVaultTokenStore()))

        // Pack invite deep link opens Add Pack sheet pre-filled with the invite token
        let packUrl = URL(string: "skillshelf://pack?invite=svi_team_pack_99")!
        let handled = await vault.handleDeepLink(packUrl)
        #expect(handled == true)
        #expect(vault.pendingPackInviteInput == "svi_team_pack_99")
        #expect(vault.showingAddPackSheet == true)

        // Setup banner dismissal flips setupBannerDismissed (restore UserDefaults after test)
        let key = "skillshelf.vault.setupBannerDismissed"
        let prev = UserDefaults.standard.object(forKey: key)
        defer {
            if let prev { UserDefaults.standard.set(prev, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        vault.setupBannerDismissed = false
        vault.dismissSetupBanner()
        #expect(vault.setupBannerDismissed == true)
    }

    @Test("Filters out built-in harness, plugin, and third-party skills from Step 3 authored uploads")
    func authoredUploadFilterExcludesBuiltInsAndPlugins() {
        let store = ShelfStore(userHome: "/Users/example")
        let vault = VaultAppState(store: store, client: VaultClient(store: store, tokenStore: InMemoryVaultTokenStore()))

        let localSummary = SkillVersionSummary(
            slug: "weekly-digest",
            state: .unpublished,
            provenance: SkillProvenance(kind: .local)
        )
        let skillsShSummary = SkillVersionSummary(
            slug: "weekly-digest",
            state: .unpublished,
            provenance: SkillProvenance(kind: .skillsSh, sourceRef: "vercel-labs/skills")
        )

        let authored = Skill(
            id: "a1", name: "Weekly Digest", slug: "weekly-digest", description: "", prompt: "",
            realPath: "/Users/example/.agents/skills/weekly-digest",
            store: SkillStore(key: "shared", label: "Shared", path: "/Users/example/.agents/skills", category: .shared),
            updatedAt: "2026-12-01T18:00:00Z", fileCount: 1, sizeBytes: 40, apps: []
        )
        let builtin = Skill(
            id: "b1", name: "Antigravity Guide", slug: "antigravity_guide", description: "", prompt: "",
            realPath: "/Users/example/.gemini/antigravity/builtin/skills/antigravity_guide",
            store: SkillStore(key: "gemini", label: "Gemini", path: "/Users/example/.gemini/antigravity/builtin/skills", category: .app),
            updatedAt: "2026-12-01T18:00:00Z", fileCount: 1, sizeBytes: 40, apps: []
        )
        let plugin = Skill(
            id: "p1", name: "Agents SDK", slug: "agents-sdk", description: "", prompt: "",
            realPath: "/Users/example/.gemini/config/plugins/cloudflare/skills/agents-sdk",
            store: SkillStore(key: "plugin:cloudflare", label: "Cloudflare", path: "/Users/example/.gemini/config/plugins/cloudflare/skills", category: .plugin),
            updatedAt: "2026-12-01T18:00:00Z", fileCount: 1, sizeBytes: 40, apps: []
        )

        #expect(vault.isAuthoredUploadCandidate(authored, versionSummary: localSummary) == true)
        #expect(vault.isAuthoredUploadCandidate(authored, versionSummary: skillsShSummary) == false)
        #expect(vault.isAuthoredUploadCandidate(builtin, versionSummary: localSummary) == false)
        #expect(vault.isAuthoredUploadCandidate(plugin, versionSummary: localSummary) == false)
    }

    @Test("Classifies SkillVault, Tracked External, and Unsaved Local tiers and filters sidebar Locations")
    func originTierClassificationAndSidebarLocations() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-tier-test-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let vaultDir = agentsDir.appendingPathComponent("acfranzen--blog-writer")
        let localDir = agentsDir.appendingPathComponent("meeting-prep")
        let extDir = agentsDir.appendingPathComponent("anatomy")
        try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: localDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: extDir, withIntermediateDirectories: true)

        try "---\nname: Blog Writer\ndescription: Drafts launch posts.\n---\n# Blog\n"
            .write(to: vaultDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Meeting Prep\ndescription: Quick local notes.\n---\n# Prep\n"
            .write(to: localDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Anatomy\ndescription: Isometric diagrams.\n---\n# Anatomy\n"
            .write(to: extDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let (vaultHash, _) = VaultClient.computeCanonicalContentHash(at: vaultDir.path)
        let extEntryJSON = """
        {
          "origin": "external",
          "vaultId": "vercel-labs/skills/anatomy",
          "namespace": "vercel-labs",
          "slug": "anatomy",
          "folderName": "anatomy",
          "skillId": "ext_1",
          "versionId": "ver_1",
          "versionNumber": 1,
          "label": "v1",
          "contentHash": "ext-hash",
          "fileCount": 1,
          "sizeBytes": 40,
          "downloadUrl": "https://skillvault.example.com/ext_1",
          "external": {
            "id": "ext_1",
            "sourceKind": "skills_sh",
            "upstreamHost": "github",
            "owner": "vercel-labs",
            "repo": "skills",
            "skillPath": "skills/anatomy",
            "trackMode": "auto",
            "commitSha": "abc1234",
            "latestCommitSha": "abc1234",
            "updateAvailable": false
          }
        }
        """
        let extEntry = try JSONDecoder().decode(VaultLockSkillEntry.self, from: Data(extEntryJSON.utf8))

        let store = ShelfStore(userHome: tempHome.path)
        let model = AppModel(store: store)
        model.vault.localState = VaultLocalState(
            baseUrl: "https://skillvault.example.com",
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            githubRepo: "acfranzen/skills",
            syncedSkills: [
                "acfranzen--blog-writer": VaultSyncedSkillState(
                    vaultId: "acfranzen/blog-writer",
                    folderName: "acfranzen--blog-writer",
                    versionNumber: 2,
                    label: "v2",
                    contentHash: vaultHash
                )
            ],
            externalSkills: [extEntry]
        )

        await model.refreshScan()

        let vaultSkill = try #require(model.scanResult.skills.first { $0.slug == "acfranzen--blog-writer" })
        let extSkill = try #require(model.scanResult.skills.first { $0.slug == "anatomy" })
        let localSkill = try #require(model.scanResult.skills.first { $0.slug == "meeting-prep" })

        #expect(model.originTier(for: vaultSkill) == .skillVault(.synced(namespace: "acfranzen", slug: "blog-writer", label: "v2")))
        #expect(model.originTier(for: extSkill) == .trackedExternal(iconKey: "skills.sh", sourceRef: "vercel-labs/skills", isCloudProfile: true, updateAvailable: false, externalEntryId: "ext_1", externalVaultId: "vercel-labs/skills/anatomy"))
        #expect(model.originTier(for: localSkill) == .unsavedLocal)
        #expect(model.isUnsavedLocalSkill(localSkill) == true)
        #expect(model.canAddLocalSkillToVault(localSkill) == true)
        #expect(model.unsavedLocalSkillCount == 1)

        let projectSkill = Skill(
            id: "proj1", name: "Brand Guidelines", slug: "brand-guidelines", description: "", prompt: "",
            realPath: "\(tempHome.path)/realie/.claude/skills/brand-guidelines",
            store: SkillStore(key: "proj:realie", label: "realie", path: "\(tempHome.path)/realie/.claude/skills", category: .project),
            updatedAt: "2026-12-02T18:00:00Z", fileCount: 1, sizeBytes: 40, apps: []
        )
        #expect(model.canAddLocalSkillToVault(projectSkill) == true)
        #expect(model.isUnsavedLocalSkill(projectSkill) == false)

        // Built-in harness skills show explicit origin subtitle and auto-detect upstream disk edits after vault copy
        let cursorBuiltInDir = tempHome.appendingPathComponent(".cursor/skills-cursor/autopilot")
        try fm.createDirectory(at: cursorBuiltInDir, withIntermediateDirectories: true)
        let autopilotMd = cursorBuiltInDir.appendingPathComponent("SKILL.md")
        try "---\nname: Autopilot\ndescription: Keep a PR merge-ready.\n---\n# Autopilot v1\n"
            .write(to: autopilotMd, atomically: true, encoding: .utf8)

        let autopilotSkill = Skill(
            id: "cur1", name: "Autopilot", slug: "autopilot", description: "Keep a PR merge-ready.", prompt: "",
            realPath: cursorBuiltInDir.path,
            store: SkillStore(key: "cursor-builtin", label: "Cursor", path: cursorBuiltInDir.deletingLastPathComponent().path, category: .app, appKey: "cursor"),
            updatedAt: "2026-12-02T18:00:00Z", fileCount: 1, sizeBytes: 60, apps: []
        )
        #expect(model.builtInOrPluginSubtitle(for: autopilotSkill) == "Cursor Built-in")
        #expect(model.canAddLocalSkillToVault(autopilotSkill) == true)
        #expect(model.isUnsavedLocalSkill(autopilotSkill) == false)

        // Simulate copying Autopilot to acfranzen/autopilot v1, then Cursor updating SKILL.md on disk
        let (v1Hash, _) = VaultClient.computeCanonicalContentHash(at: cursorBuiltInDir.path)
        model.vault.localState.syncedSkills["acfranzen--autopilot"] = VaultSyncedSkillState(
            vaultId: "acfranzen/autopilot",
            folderName: "acfranzen--autopilot",
            versionNumber: 1,
            label: "v1",
            contentHash: v1Hash
        )
        #expect(model.originTier(for: autopilotSkill) == .skillVault(.synced(namespace: "acfranzen", slug: "autopilot", label: "v1")))

        try "---\nname: Autopilot\ndescription: Keep a PR merge-ready.\n---\n# Autopilot v2 from Cursor\n"
            .write(to: autopilotMd, atomically: true, encoding: .utf8)
        #expect(model.originTier(for: autopilotSkill) == .skillVault(.localDraft(namespace: "acfranzen", slug: "autopilot", baseLabel: "v1")))

        // External skills stored in syncedSkills with origin == "external" MUST stay .trackedExternal (never hijack into .skillVault)
        model.vault.localState.syncedSkills["anatomy"] = VaultSyncedSkillState(
            origin: "external",
            vaultId: "vercel-labs/skills/anatomy",
            folderName: "anatomy",
            versionNumber: 1,
            label: "v1",
            contentHash: "ext-hash"
        )
        #expect(model.originTier(for: extSkill) == .trackedExternal(iconKey: "skills.sh", sourceRef: "vercel-labs/skills", isCloudProfile: true, updateAvailable: false, externalEntryId: "ext_1", externalVaultId: "vercel-labs/skills/anatomy"))

        // Unsynced folder containing "--" is NOT treated as a SkillVault draft
        let randomHyphenDir = agentsDir.appendingPathComponent("team--untracked")
        try fm.createDirectory(at: randomHyphenDir, withIntermediateDirectories: true)
        try "---\nname: Untracked\n---\n# Hi\n".write(to: randomHyphenDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let untrackedHyphenSkill = Skill(
            id: "uh1", name: "Untracked", slug: "team--untracked", description: "", prompt: "",
            realPath: randomHyphenDir.path,
            store: SkillStore(key: "shared", label: "skills.sh", path: agentsDir.path, category: .shared),
            updatedAt: "2026-12-02T18:00:00Z", fileCount: 1, sizeBytes: 20, apps: []
        )
        #expect(model.originTier(for: untrackedHyphenSkill) == .unsavedLocal)
        #expect(model.displayOriginLabel(for: untrackedHyphenSkill) == "Local folder")

        // Canonical hash matches ZipArchiveWriter ignored dirs (__pycache__, dist)
        let ignoredDir = localDir.appendingPathComponent("__pycache__")
        try fm.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        let hashBeforeIgnored = VaultClient.computeCanonicalContentHash(at: localDir.path).contentHash
        try "compiled".write(to: ignoredDir.appendingPathComponent("a.pyc"), atomically: true, encoding: .utf8)
        let hashAfterIgnored = VaultClient.computeCanonicalContentHash(at: localDir.path).contentHash
        #expect(hashBeforeIgnored == hashAfterIgnored)

        model.sidebarSelection = .unsavedLocal
        #expect(model.flatCollapsedSkills.map(\.skill.slug) == ["meeting-prep"])
        #expect(model.navigationHeadline.title == "Custom")

        model.sidebarSelection = .vaultCloud
        let cloudSlugs = Set(model.flatCollapsedSkills.map(\.skill.slug))
        #expect(cloudSlugs.contains("acfranzen--blog-writer"))
        #expect(cloudSlugs.contains("anatomy"))
        #expect(!cloudSlugs.contains("meeting-prep"))

        // Sign out clears syncedSkills so no ghost SkillVault state lingers
        model.vault.signOut()
        #expect(model.vault.localState.syncedSkills.isEmpty)
        #expect(model.originTier(for: vaultSkill) == .unsavedLocal)
    }

    @Test("E2E: pull never triggers re-push, edit→push→pull v2 settles to 0 pending, and external skills toggle cleanly")
    func fullPullPushAndExternalEndToEnd() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-e2e-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        // Prepare realistic zip archives for fitz@v1, fitz@v2, simply@v1, and external bro@v1/v2
        func makeZip(name: String, files: [String: String]) throws -> (data: Data, hash: String) {
            let dir = tempHome.appendingPathComponent("fixture-\(name)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for (rel, body) in files {
                let target = dir.appendingPathComponent(rel)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try body.write(to: target, atomically: true, encoding: .utf8)
            }
            let (hash, _) = VaultClient.computeCanonicalContentHash(at: dir.path)
            let (zipData, _) = ZipArchiveWriter.buildZipData(fromSources: [(dirPath: dir.path, prefixDirName: nil)])
            return (zipData, hash)
        }

        // Note: fitz@v1 has NO metadata.content_hash in SKILL.md (real-world GitHub skill!)
        let fitzV1 = try makeZip(name: "fitz-v1", files: [
            "SKILL.md": "---\nname: Fitz\ndescription: Pinterest to Depop\n---\n# Fitz v1\n",
            "references/style-profile.md": "# Style Profile\n"
        ])
        let fitzV3 = try makeZip(name: "fitz-v3", files: [
            "SKILL.md": "---\nname: Fitz\ndescription: Pinterest to Depop\nmetadata:\n  version: \"v3\"\n  vault_id: \"acfranzen/fitz\"\n---\n# Fitz v3 from teammate\n",
            "references/style-profile.md": "# Style Profile v3\n"
        ])
        let simplyV1 = try makeZip(name: "simply-v1", files: [
            "SKILL.md": "---\nname: Simply\ndescription: Plain prose\n---\n# Simply\n"
        ])
        let broV1 = try makeZip(name: "bro-v1", files: [
            "SKILL.md": "---\nname: Bro\ndescription: Plain English\n---\n# Bro v1\n"
        ])
        let broV2 = try makeZip(name: "bro-v2", files: [
            "SKILL.md": "---\nname: Bro\ndescription: Plain English\n---\n# Bro v2 updated\n"
        ])

        // Seed un-namespaced `simply` on disk (matching simplyV1 hash) + local skills.sh `bro`
        let simplyDiskDir = agentsDir.appendingPathComponent("simply")
        try fm.createDirectory(at: simplyDiskDir, withIntermediateDirectories: true)
        try "---\nname: Simply\ndescription: Plain prose\n---\n# Simply\n"
            .write(to: simplyDiskDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let broDiskDir = agentsDir.appendingPathComponent("bro")
        try fm.createDirectory(at: broDiskDir, withIntermediateDirectories: true)
        try "---\nname: Bro\ndescription: Plain English\n---\n# Bro v1\n"
            .write(to: broDiskDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let lockFile = SkillsShLockFile(skills: [
            "bro": SkillsShLockEntry(
                source: "backnotprop/bro",
                sourceType: "github",
                sourceUrl: "https://github.com/backnotprop/bro.git",
                skillPath: "skills/bro/SKILL.md",
                skillFolderHash: "19def6229f89686253063fb9d795a6d45a246046"
            )
        ])
        let lockData = try JSONEncoder().encode(lockFile)
        try lockData.write(to: tempHome.appendingPathComponent(".agents/.skill-lock.json"))

        // Stateful mock SkillVault backend
        var fitzRemoteVersion = 1
        var fitzRemoteLabel = "v1"
        var fitzRemoteHash = fitzV1.hash
        var fitzRemoteZip = fitzV1.data
        var lockRev = 2
        var includeExternalBro = false
        var broVersion = 1
        var broUpdateAvailable = false

        func currentLockJson() -> [String: Any] {
            var skillsArr: [[String: Any]] = [
                [
                    "origin": "vault",
                    "vaultId": "acfranzen/fitz",
                    "namespace": "acfranzen",
                    "slug": "fitz",
                    "folderName": "acfranzen--fitz",
                    "skillId": "01JFITZ",
                    "versionId": "01JFITZV\(fitzRemoteVersion)",
                    "versionNumber": fitzRemoteVersion,
                    "label": fitzRemoteLabel,
                    "contentHash": fitzRemoteHash,
                    "fileCount": 2,
                    "sizeBytes": fitzRemoteZip.count,
                    "downloadUrl": "https://vault.test/v1/skills/acfranzen/fitz/versions/\(fitzRemoteLabel)/archive"
                ],
                [
                    "origin": "vault",
                    "vaultId": "acfranzen/simply",
                    "namespace": "acfranzen",
                    "slug": "simply",
                    "folderName": "acfranzen--simply",
                    "skillId": "01JSIMPLY",
                    "versionId": "01JSIMPLYV1",
                    "versionNumber": 1,
                    "label": "v1",
                    "contentHash": simplyV1.hash,
                    "fileCount": 1,
                    "sizeBytes": simplyV1.data.count,
                    "downloadUrl": "https://vault.test/v1/skills/acfranzen/simply/versions/v1/archive"
                ]
            ]
            if includeExternalBro {
                let hash = broVersion == 1 ? broV1.hash : broV2.hash
                let size = broVersion == 1 ? broV1.data.count : broV2.data.count
                let sha = broVersion == 1 ? "1111111aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa" : "2222222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
                skillsArr.append([
                    "origin": "external",
                    "vaultId": "backnotprop/bro",
                    "namespace": "backnotprop",
                    "slug": "bro",
                    "folderName": "bro",
                    "skillId": "01JEXTBRO",
                    "versionId": "01JSNAPBRO\(broVersion)",
                    "versionNumber": 1,
                    "label": String(sha.prefix(7)),
                    "contentHash": hash,
                    "gitCommitSha": sha,
                    "fileCount": 1,
                    "sizeBytes": size,
                    "downloadUrl": "https://vault.test/v1/external-skills/01JSNAPBRO\(broVersion)/archive",
                    "external": [
                        "id": "01JEXTBRO",
                        "sourceKind": "skills_sh",
                        "upstreamHost": "github",
                        "owner": "backnotprop",
                        "repo": "bro",
                        "skillPath": "skills/bro",
                        "trackMode": "pinned",
                        "commitSha": sha,
                        "latestCommitSha": broUpdateAvailable ? "2222222bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" : sha,
                        "updateAvailable": broUpdateAvailable
                    ]
                ])
            }
            return [
                "profile": "default",
                "profileId": "01JPROF",
                "lockRevision": lockRev,
                "updatedAt": "2026-12-02T18:40:00Z",
                "packs": [],
                "skills": skillsArr
            ]
        }

        func jsonResp(_ req: URLRequest, _ status: Int, _ obj: Any) throws -> (HTTPURLResponse, Data) {
            let data = try JSONSerialization.data(withJSONObject: obj)
            let res = HTTPURLResponse(
                url: req.url!,
                statusCode: status,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (res, data)
        }

        func readBody(_ req: URLRequest) -> Data {
            if let direct = req.httpBody { return direct }
            guard let stream = req.httpBodyStream else { return Data() }
            stream.open()
            defer { stream.close() }
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buf, maxLength: buf.count)
                if count <= 0 { break }
                out.append(buf, count: count)
            }
            return out
        }

        AppE2EMockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/v1/me" && req.httpMethod == "GET" {
                return try jsonResp(req, 200, [
                    "user": ["id": "01JU", "handle": "acfranzen"],
                    "githubConnected": true,
                    "personalNamespace": [
                        "id": "01JNS",
                        "slug": "acfranzen",
                        "kind": "user",
                        "storageMode": "github",
                        "githubOwner": "acfranzen",
                        "githubRepo": "skillvault",
                        "githubBranch": "main",
                        "githubVisibility": "private"
                    ],
                    "organizations": [],
                    "token": ["id": "01JT", "name": "test", "prefix": "sv_test", "scopes": ["*"]]
                ])
            }
            if path == "/v1/profiles/default/lock" && req.httpMethod == "GET" {
                return try jsonResp(req, 200, currentLockJson())
            }
            if path.hasPrefix("/v1/skills/acfranzen/fitz/versions/") && path.hasSuffix("/archive") {
                let res = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: [
                        "Content-Type": "application/zip",
                        "X-SkillVault-Content-Hash": fitzRemoteHash
                    ]
                )!
                return (res, fitzRemoteZip)
            }
            if path == "/v1/skills/acfranzen/fitz" && req.httpMethod == "GET" {
                return try jsonResp(req, 200, [
                    "id": "01JFITZ",
                    "vaultId": "acfranzen/fitz",
                    "folderName": "acfranzen--fitz",
                    "namespace": "acfranzen",
                    "slug": "fitz",
                    "name": "Fitz",
                    "description": "Pinterest to Depop",
                    "visibility": "private",
                    "latestVersion": [
                        "id": "01JFITZV\(fitzRemoteVersion)",
                        "versionNumber": fitzRemoteVersion,
                        "label": fitzRemoteLabel,
                        "contentHash": fitzRemoteHash,
                        "fileCount": 2,
                        "sizeBytes": fitzRemoteZip.count,
                        "publishedAt": "2026-12-02T18:40:00Z"
                    ],
                    "versions": []
                ])
            }
            if path == "/v1/skills/acfranzen/fitz/versions" && req.httpMethod == "POST" {
                let bodyObj = (try? JSONSerialization.jsonObject(with: readBody(req))) as? [String: Any]
                let newHash = (bodyObj?["contentHash"] as? String) ?? fitzRemoteHash
                let b64 = (bodyObj?["archiveBase64"] as? String) ?? ""
                fitzRemoteVersion += 1
                fitzRemoteLabel = "v\(fitzRemoteVersion)"
                fitzRemoteHash = newHash
                if let decoded = Data(base64Encoded: b64) { fitzRemoteZip = decoded }
                lockRev += 1
                return try jsonResp(req, 201, [
                    "skill": [
                        "id": "01JFITZ",
                        "vaultId": "acfranzen/fitz",
                        "folderName": "acfranzen--fitz",
                        "namespace": "acfranzen",
                        "slug": "fitz"
                    ],
                    "version": [
                        "id": "01JFITZV\(fitzRemoteVersion)",
                        "versionNumber": fitzRemoteVersion,
                        "label": fitzRemoteLabel,
                        "contentHash": fitzRemoteHash,
                        "fileCount": 2,
                        "sizeBytes": fitzRemoteZip.count,
                        "publishedAt": "2026-12-02T18:41:00Z"
                    ]
                ])
            }
            if path == "/v1/profiles/default/external-skills" && req.httpMethod == "POST" {
                includeExternalBro = true
                broVersion = 1
                broUpdateAvailable = false
                lockRev += 1
                let lock = currentLockJson()
                let skills = lock["skills"] as! [[String: Any]]
                return try jsonResp(req, 201, [
                    "externalSkill": skills.last!,
                    "lock": lock
                ])
            }
            if path == "/v1/profiles/default/external-skills/01JEXTBRO" && req.httpMethod == "PATCH" {
                broVersion = 2
                broUpdateAvailable = false
                lockRev += 1
                let lock = currentLockJson()
                let skills = lock["skills"] as! [[String: Any]]
                return try jsonResp(req, 200, [
                    "externalSkill": skills.last!,
                    "lock": lock
                ])
            }
            if path == "/v1/profiles/default/external-skills/01JEXTBRO" && req.httpMethod == "DELETE" {
                includeExternalBro = false
                lockRev += 1
                return try jsonResp(req, 200, [
                    "removed": "01JEXTBRO",
                    "lockRevision": lockRev,
                    "lock": currentLockJson()
                ])
            }
            if path == "/v1/external-skills/01JSNAPBRO2/archive" && req.httpMethod == "GET" {
                let res = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: [
                        "Content-Type": "application/zip",
                        "X-SkillVault-Content-Hash": broV2.hash
                    ]
                )!
                return (res, broV2.data)
            }
            return try jsonResp(req, 404, ["error": ["code": "not_found", "message": path]])
        }

        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [AppE2EMockURLProtocol.self]
        let mockSession = URLSession(configuration: cfg)
        let client = VaultClient(
            store: store,
            tokenStore: InMemoryVaultTokenStore(initialToken: "sv_e2e_token"),
            session: mockSession
        )
        try client.saveLocalState(VaultLocalState(
            baseUrl: "https://vault.test",
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skillvault"
        ))

        let model = AppModel(store: store, vaultClient: client)
        await model.refreshScan()
        await model.vault.refreshStatus()

        // 1. Before pulling fitz: fitz is in cloud only (1 pending), simply matches disk hash (0 pending)
        let beforePull = VaultCloudPopoverView.computeSummary(model: model)
        #expect(beforePull.synced == 2)
        #expect(beforePull.pending == 1)

        // 2. Pull fitz@v1 -> MUST immediately settle to 0 pending (NO re-push bug!)
        let pulledOk = await model.vault.pullSkill(namespace: "acfranzen", slug: "fitz", version: "v1")
        #expect(pulledOk == true)
        await model.refreshScan()
        await model.vault.refreshStatus()

        let fitzSkill = try #require(model.scanResult.skills.first { $0.slug == "acfranzen--fitz" })
        #expect(model.vault.skillCloudStatus(for: fitzSkill) == .synced(namespace: "acfranzen", slug: "fitz", label: "v1"))
        let afterPull = VaultCloudPopoverView.computeSummary(model: model)
        #expect(afterPull.synced == 2)
        #expect(afterPull.pending == 0)

        // 3. Edit fitz locally -> flips to 1 pending (localDraft), then Push -> returns to 0 pending (v2)
        try "---\nname: Fitz\ndescription: Pinterest to Depop\n---\n# Fitz v2 local edit\n"
            .write(toFile: (fitzSkill.realPath as NSString).appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        #expect(model.vault.skillCloudStatus(for: fitzSkill) == .localDraft(namespace: "acfranzen", slug: "fitz", baseLabel: "v1"))
        #expect(VaultCloudPopoverView.computeSummary(model: model).pending == 1)

        let pushedOk = await model.vault.publishSkill(fitzSkill, targetNamespace: "acfranzen", note: "Edit", force: false, migrateIfLegacy: false)
        #expect(pushedOk == true)
        await model.refreshScan()
        await model.vault.refreshStatus()
        #expect(model.vault.skillCloudStatus(for: fitzSkill) == .synced(namespace: "acfranzen", slug: "fitz", label: "v2"))
        #expect(VaultCloudPopoverView.computeSummary(model: model).pending == 0)

        // 4. Remote advances to v3 -> 1 pending (Pull ↓) -> Pull v3 -> 0 pending immediately
        fitzRemoteVersion = 3
        fitzRemoteLabel = "v3"
        fitzRemoteHash = fitzV3.hash
        fitzRemoteZip = fitzV3.data
        lockRev += 1
        await model.vault.refreshStatus()
        #expect(model.vault.skillCloudStatus(for: fitzSkill) == .updateAvailable(namespace: "acfranzen", slug: "fitz", currentLabel: "v2", remoteLabel: "v3"))
        #expect(VaultCloudPopoverView.computeSummary(model: model).pending == 1)

        let pulledV3 = await model.vault.pullSkill(namespace: "acfranzen", slug: "fitz", version: "v3")
        #expect(pulledV3 == true)
        await model.refreshScan()
        await model.vault.refreshStatus()
        #expect(model.vault.skillCloudStatus(for: fitzSkill) == .synced(namespace: "acfranzen", slug: "fitz", label: "v3"))
        #expect(VaultCloudPopoverView.computeSummary(model: model).pending == 0)

        // 5. External skills.sh skill `bro`: Add -> 3 synced / 0 pending -> Upstream update -> Apply -> 0 pending -> Remove -> 2 synced
        let broSkill = try #require(model.scanResult.skills.first { $0.slug == "bro" })
        let broSummary = model.versionSummary(for: broSkill)
        let addedExt = await model.vault.toggleExternalSkillInCloudProfile(broSkill, versionSummary: broSummary, include: true, trackMode: "pinned")
        #expect(addedExt == true)
        #expect(VaultCloudPopoverView.computeSummary(model: model) == (synced: 3, pending: 0))

        broUpdateAvailable = true
        await model.vault.refreshStatus()
        #expect(VaultCloudPopoverView.computeSummary(model: model) == (synced: 3, pending: 1))

        let appliedExt = await model.vault.applyExternalSkillUpdate(id: "01JEXTBRO", vaultId: "backnotprop/bro")
        #expect(appliedExt == true)
        await model.refreshScan()
        #expect(VaultCloudPopoverView.computeSummary(model: model) == (synced: 3, pending: 0))
        let updatedBroMd = try String(contentsOfFile: (broDiskDir.path as NSString).appendingPathComponent("SKILL.md"), encoding: .utf8)
        #expect(updatedBroMd.contains("# Bro v2 updated"))

        let removedExt = await model.vault.removeExternalSkillFromProfile(id: "01JEXTBRO", vaultId: "backnotprop/bro")
        #expect(removedExt == true)
        #expect(VaultCloudPopoverView.computeSummary(model: model) == (synced: 2, pending: 0))
    }

    @Test("Pass-2 regressions: zip keeps cache-named files, partial vault.json decodes, protected paths stay safe, migration updates disabled symlinkTarget")
    func pass2Regressions() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-pass2-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let skillDir = agentsDir.appendingPathComponent("next-cache")
        try fm.createDirectory(at: skillDir.appendingPathComponent("cache"), withIntermediateDirectories: true)
        try "---\nname: Next Cache\n---\n# Body\n".write(to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "# Cache Strategy\n".write(to: skillDir.appendingPathComponent("cache-strategy.md"), atomically: true, encoding: .utf8)
        try "FOO=bar\n".write(to: skillDir.appendingPathComponent(".env"), atomically: true, encoding: .utf8)
        try "ignored".write(to: skillDir.appendingPathComponent("cache/temp.bin"), atomically: true, encoding: .utf8)

        // Bug #3: ZipArchiveWriter MUST include regular files named cache-strategy.md and .env, while ignoring cache/ directory
        let (zipData, fileCount) = ZipArchiveWriter.buildZipData(fromSources: [(dirPath: skillDir.path, prefixDirName: nil)])
        #expect(fileCount == 3)
        let zipUrl = tempHome.appendingPathComponent("test.zip")
        try zipData.write(to: zipUrl)
        let extractedDir = tempHome.appendingPathComponent("extracted")
        try fm.createDirectory(at: extractedDir, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", zipUrl.path, "-d", extractedDir.path]
        try unzip.run()
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        let extractedFiles = Set((try fm.contentsOfDirectory(atPath: extractedDir.path)))
        #expect(extractedFiles == Set(["SKILL.md", "cache-strategy.md", ".env"]))

        // Bug #16 & #2: Partial vault.json decodes resiliently and activeBaseUrl upgrades dead vault.skillemetry.ai
        let store = ShelfStore(userHome: tempHome.path)
        try store.ensureDirs()
        let partialJson = """
        {
          "baseUrl": "https://vault.skillemetry.ai",
          "accountHandle": "acfranzen",
          "syncedSkills": {
            "acfranzen--fitz": {
              "vaultId": "acfranzen/fitz",
              "folderName": "acfranzen--fitz",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "abc123"
            }
          }
        }
        """
        try Data(partialJson.utf8).write(to: URL(fileURLWithPath: store.vaultStatePath))
        let client = VaultClient(store: store, tokenStore: InMemoryVaultTokenStore(initialToken: "sv_tok"))
        let loaded = client.loadLocalState()
        #expect(loaded.accountHandle == "acfranzen")
        #expect(loaded.syncedSkills["acfranzen--fitz"]?.label == "v1")
        #expect(client.activeBaseUrl() == VaultLocalState.defaultServiceBaseUrl)

        // Bug #4: Protected non-overwrite paths cover built-ins & git repos, NOT ~/.agents/skills
        let repoRoot = tempHome.appendingPathComponent("myrepo")
        try fm.createDirectory(at: repoRoot.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let repoSkillDir = repoRoot.appendingPathComponent(".claude/skills/repo-skill")
        try fm.createDirectory(at: repoSkillDir, withIntermediateDirectories: true)
        try "---\nname: Repo Skill\n---\n# Hi\n".write(to: repoSkillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        #expect(VaultClient.isProtectedNonOverwritePath(repoSkillDir.path, home: tempHome.path) == true)
        #expect(VaultClient.isProtectedNonOverwritePath("\(tempHome.path)/.cursor/skills-cursor/autopilot", home: tempHome.path) == true)
        #expect(VaultClient.isProtectedNonOverwritePath(skillDir.path, home: tempHome.path) == false)

        // Store.toggleSkillApp refuses to quarantine a physical .project skill directory
        let projSkill = Skill(
            id: "proj-1",
            name: "Repo Skill",
            slug: "repo-skill",
            description: "",
            prompt: "",
            realPath: repoSkillDir.path,
            store: SkillStore(key: "proj:myrepo", label: "myrepo", path: repoSkillDir.deletingLastPathComponent().path, category: .project),
            updatedAt: "2026-12-02T18:00:00Z",
            fileCount: 1,
            sizeBytes: 30,
            apps: [SkillAppEntry(app: "claude", path: repoSkillDir.path, kind: .copy, enabled: true)]
        )
        let dummyScan = ScanResult(
            skills: [projSkill],
            apps: [],
            stores: [],
            summary: ShelfSummary(totalSkills: 1, totalPlaces: 1, totalApps: 1, totalStores: 1, worthALookCount: 0),
            scannedAt: "2026-12-02T18:00:00Z",
            watchedFolders: []
        )
        let disableProj = store.toggleSkillApp(skill: projSkill, app: "claude", enabled: false, scanResult: dummyScan)
        #expect(disableProj.success == false)
        #expect(fm.fileExists(atPath: repoSkillDir.path) == true)

        // Bug #10: migrateLegacySkillToNamespaced updates disabledSkills.symlinkTarget only for matching skill & rejects nested slug
        let legacyDir = agentsDir.appendingPathComponent("my-tool")
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try "---\nname: My Tool\n---\n# Tool\n".write(to: legacyDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let legacyReal = ShelfStore.resolveRealPath(legacyDir.path)
        let legacyId = PathUtils.sha1Prefix(legacyReal, length: 16)
        var shelfState = store.loadState()
        shelfState.disabledSkills = [
            DisabledSkillRecord(
                skillId: legacyId,
                app: "claude",
                slug: "my-tool",
                originalPath: "~/.claude/skills/my-tool",
                quarantinePath: "",
                isSymlink: true,
                symlinkTarget: legacyDir.path,
                disabledAt: "2026-12-02T18:00:00Z"
            ),
            DisabledSkillRecord(
                skillId: "unrelated-copy-id",
                app: "cursor",
                slug: "my-tool",
                originalPath: "~/other-repo/.cursor/skills/my-tool",
                quarantinePath: "",
                isSymlink: true,
                symlinkTarget: "/tmp/unrelated/my-tool",
                disabledAt: "2026-12-02T18:00:00Z"
            )
        ]
        try store.saveState(shelfState)

        let migrated = try VaultNamespaceHelper.migrateLegacySkillToNamespaced(
            slug: "my-tool",
            namespace: "acfranzen",
            store: store,
            stampVaultMetadata: false
        )
        let updatedState = store.loadState()
        let migratedRec = try #require(updatedState.disabledSkills.first { $0.app == "claude" })
        let unrelatedRec = try #require(updatedState.disabledSkills.first { $0.app == "cursor" })
        #expect(migratedRec.slug == "acfranzen--my-tool")
        #expect(migratedRec.symlinkTarget == migrated.newPath)
        #expect(migratedRec.originalPath == "~/.claude/skills/acfranzen--my-tool")
        #expect(unrelatedRec.skillId == "unrelated-copy-id")
        #expect(unrelatedRec.slug == "my-tool")
        #expect(unrelatedRec.symlinkTarget == "/tmp/unrelated/my-tool")

        #expect(throws: Error.self) {
            _ = try VaultNamespaceHelper.migrateLegacySkillToNamespaced(
                slug: "nested/my-tool",
                namespace: "acfranzen",
                store: store,
                stampVaultMetadata: false
            )
        }

        // Bug #10: Duplicate-slug isolation — when ~/.agents/skills/acfranzen--my-tool exists,
        // a separate repo copy named `my-tool` is NOT falsely claimed as synced
        let vault = VaultAppState(store: store, client: client)
        let migratedHash = VaultClient.computeCanonicalContentHash(at: migrated.newPath).contentHash
        vault.localState.syncedSkills["acfranzen--my-tool"] = VaultSyncedSkillState(
            vaultId: "acfranzen/my-tool",
            folderName: "acfranzen--my-tool",
            versionNumber: 1,
            label: "v1",
            contentHash: migratedHash
        )
        let separateCopy = Skill(
            id: "sep-1",
            name: "My Tool",
            slug: "my-tool",
            description: "",
            prompt: "",
            realPath: repoSkillDir.path,
            store: projSkill.store,
            updatedAt: "2026-12-02T18:00:00Z",
            fileCount: 1,
            sizeBytes: 30,
            apps: []
        )
        #expect(vault.skillCloudStatus(for: separateCopy) == .localUnsynced)

        // Bug #5 & #12: signOut clears setup import state & cached token
        vault.lastImportedSkills = [VaultImportedSkillBrief(slug: "fitz", vaultId: "acfranzen/fitz", version: "v1", status: "imported")]
        vault.lastImportedSkillCount = 1
        vault.lastLinkedRepoVisibility = "public"
        vault.lastLinkedRepoCreated = true
        vault.signOut()
        #expect(vault.hasCachedToken == false)
        #expect(vault.isSignedIn == false)
        #expect(vault.lastImportedSkills.isEmpty)
        #expect(vault.lastImportedSkillCount == 0)
        #expect(vault.lastLinkedRepoVisibility == nil)
        #expect(vault.lastLinkedRepoCreated == false)
    }

    @Test("Pass-3 regressions: subdir hash invalidation, bare-slug protection, org repo label, sign-out sidebar reset, baseUrl observation, CLI logout")
    func pass3AppRegressions() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-pass3-app-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let fitzDir = agentsDir.appendingPathComponent("acfranzen--fitz")
        let refsDir = fitzDir.appendingPathComponent("references")
        try fm.createDirectory(at: refsDir, withIntermediateDirectories: true)
        try "---\nname: Fitz\n---\n# Fitz\n".write(to: fitzDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let styleProfile = refsDir.appendingPathComponent("style-profile.md")
        try "# Profile v1\n".write(to: styleProfile, atomically: true, encoding: .utf8)

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_test_pass3")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        let model = AppModel(store: store)
        let vault = VaultAppState(store: store, client: client)
        let v1Hash = VaultClient.computeCanonicalContentHash(at: fitzDir.path).contentHash
        vault.localState = VaultLocalState(
            baseUrl: VaultLocalState.defaultServiceBaseUrl,
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            githubRepo: "acfranzen/skillvault",
            syncedSkills: [
                "acfranzen--fitz": VaultSyncedSkillState(
                    vaultId: "acfranzen/fitz",
                    folderName: "acfranzen--fitz",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: v1Hash
                )
            ]
        )

        let fitzSkill = Skill(
            id: "fitz-1",
            name: "Fitz",
            slug: "acfranzen--fitz",
            description: "",
            prompt: "",
            realPath: fitzDir.path,
            store: SkillStore(key: "shared", label: "skills.sh", path: agentsDir.path, category: .shared),
            updatedAt: "2026-12-03T00:00:00Z",
            fileCount: 2,
            sizeBytes: 50,
            apps: []
        )

        // Bug #2: Prime hash cache on v1, then edit nested references/style-profile.md (root dir & SKILL.md untouched!)
        #expect(vault.skillCloudStatus(for: fitzSkill) == .synced(namespace: "acfranzen", slug: "fitz", label: "v1"))
        try "# Profile v2 — updated with new Pinterest board notes\n".write(to: styleProfile, atomically: true, encoding: .utf8)
        #expect(vault.skillCloudStatus(for: fitzSkill) == .localDraft(namespace: "acfranzen", slug: "fitz", baseLabel: "v1"))

        // Bug #9: Personal repo label only applies to personal namespace, never org/team packs
        #expect(vault.displayRepoOrNamespace(for: "acfranzen") == "acfranzen/skillvault")
        #expect(vault.displayRepoOrNamespace(for: "realie") == "realie")

        // Bug #1: Unpulled org pack skill in profileLock MUST NOT hijack unrelated project/built-in/skills.sh copy by bare slug
        let lockJSON = """
        {
          "profile": "default",
          "profileId": "prof_1",
          "lockRevision": 2,
          "updatedAt": "2026-12-03T00:00:00Z",
          "packs": [],
          "skills": [
            {
              "origin": "vault",
              "vaultId": "realie/deploy",
              "namespace": "realie",
              "slug": "deploy",
              "folderName": "realie--deploy",
              "skillId": "sk_1",
              "versionId": "ver_1",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "remote-hash-1",
              "fileCount": 1,
              "sizeBytes": 20,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/skills/realie/deploy/versions/v1/archive"
            }
          ]
        }
        """
        vault.profileLock = try JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(lockJSON.utf8))
        let projDeployDir = tempHome.appendingPathComponent("repo/.claude/skills/deploy")
        try fm.createDirectory(at: projDeployDir, withIntermediateDirectories: true)
        try "---\nname: Deploy\n---\n# Unrelated project skill\n".write(to: projDeployDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let projDeploySkill = Skill(
            id: "proj-deploy",
            name: "Deploy",
            slug: "deploy",
            description: "",
            prompt: "",
            realPath: projDeployDir.path,
            store: SkillStore(key: "proj:repo", label: "repo", path: projDeployDir.deletingLastPathComponent().path, category: .project),
            updatedAt: "2026-12-03T00:00:00Z",
            fileCount: 1,
            sizeBytes: 30,
            apps: []
        )
        #expect(vault.skillCloudStatus(for: projDeploySkill) == .localUnsynced)

        // Bug #18: updateBaseUrl normalizes trailing slash and updates vault.baseUrl immediately
        vault.updateBaseUrl("https://custom-vault.example.com/")
        #expect(vault.baseUrl == "https://custom-vault.example.com")

        // Bug #4: External CLI logout clears in-memory profileLock on refreshStatus()
        try tokenStore.deleteToken(account: "default")
        await vault.refreshStatus()
        #expect(vault.hasCachedToken == false)
        #expect(vault.profileLock == nil)

        // Bug #13: Signing out while on .vaultCloud resets sidebarSelection to .all
        model.vault.localState.accountHandle = "acfranzen"
        model.sidebarSelection = .vaultCloud
        model.vault.signOut()
        #expect(model.sidebarSelection == .all)
    }

    @Test("Count + Date update copy formatter produces human-readable subtitles with zero git hashes")
    func countAndDateUpdateCopyFormatter() throws {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(VaultUpdateCopyFormatter.parseISODate("2026-12-03T15:00:00Z"))

        #expect(
            VaultUpdateCopyFormatter.externalUpdateSubtitle(
                updatesBehind: 4,
                latestCommittedAt: "2026-12-02T14:30:00Z",
                now: now,
                calendar: utc
            ) == "4 updates · Updated Dec 2"
        )
        #expect(
            VaultUpdateCopyFormatter.externalUpdateSubtitle(
                updatesBehind: 1,
                latestCommittedAt: "2026-12-03T10:15:00Z",
                now: now,
                calendar: utc
            ) == "1 update · Updated today"
        )
        #expect(
            VaultUpdateCopyFormatter.externalUpdateSubtitle(
                updatesBehind: 2,
                latestCommittedAt: nil,
                now: now,
                calendar: utc
            ) == "2 updates available"
        )
        #expect(
            VaultUpdateCopyFormatter.personalUpdateSubtitle(
                currentLabel: "v1",
                remoteLabel: "v3",
                localVersionNumber: 1,
                remoteVersionNumber: 3,
                publishedAt: "2026-11-29T18:00:00Z",
                now: now,
                calendar: utc
            ) == "v1 → v3 (2 updates) · Updated Nov 29"
        )
        #expect(
            VaultUpdateCopyFormatter.personalUpdateSubtitle(
                currentLabel: "v1",
                remoteLabel: "v2",
                localVersionNumber: 1,
                remoteVersionNumber: 2,
                publishedAt: "2026-12-02T18:00:00Z",
                now: now,
                calendar: utc
            ) == "v1 → v2 · Updated Dec 2"
        )
        let nov20 = try #require(VaultUpdateCopyFormatter.parseISODate("2026-11-20T12:00:00Z"))
        #expect(
            VaultUpdateCopyFormatter.localDraftSubtitle(
                baseLabel: "v1",
                editedDate: now,
                now: now,
                calendar: utc
            ) == "Edited today · ready for v2"
        )
        #expect(
            VaultUpdateCopyFormatter.localDraftSubtitle(
                baseLabel: "v1",
                editedDate: nov20,
                now: now,
                calendar: utc
            ) == "Edited Nov 20 · ready for v2"
        )
    }

    @Test("Vault popover separates updates vs pushes and never renders raw commit SHAs")
    func popoverDetailedSummaryAndHumanCopy() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-copy-e2e-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let blogDir = agentsDir.appendingPathComponent("acfranzen--blog-writer")
        let broDir = agentsDir.appendingPathComponent("bro")
        try fm.createDirectory(at: blogDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: broDir, withIntermediateDirectories: true)
        try "---\nname: Blog Writer\n---\n# Local edit\n".write(to: blogDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Bro\n---\n# v1\n".write(to: broDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_copy_test")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        try client.saveLocalState(VaultLocalState(
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            syncedSkills: [
                "acfranzen--blog-writer": VaultSyncedSkillState(
                    origin: "vault",
                    vaultId: "acfranzen/blog-writer",
                    folderName: "acfranzen--blog-writer",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: "old-synced-hash"
                )
            ]
        ))

        let model = AppModel(store: store, vaultClient: client)
        await model.refreshScan()
        let lockJSON = """
        {
          "profile": "default",
          "profileId": "prof_1",
          "lockRevision": 5,
          "updatedAt": "2026-12-03T12:00:00Z",
          "packs": [],
          "skills": [
            {
              "origin": "vault",
              "vaultId": "acfranzen/blog-writer",
              "namespace": "acfranzen",
              "slug": "blog-writer",
              "folderName": "acfranzen--blog-writer",
              "skillId": "sk_blog",
              "versionId": "ver_1",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "old-synced-hash",
              "publishedAt": "2026-11-20T12:00:00Z",
              "fileCount": 1,
              "sizeBytes": 120,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/skills/acfranzen/blog-writer/versions/v1/archive"
            },
            {
              "origin": "external",
              "vaultId": "backnotprop/bro",
              "namespace": "backnotprop",
              "slug": "bro",
              "folderName": "bro",
              "skillId": "ext_bro",
              "versionId": "snap_1",
              "versionNumber": 1,
              "label": "1111111",
              "contentHash": "ext-hash-1",
              "gitCommitSha": "1111111111111111111111111111111111111111",
              "publishedAt": "2026-07-04T12:00:00Z",
              "fileCount": 1,
              "sizeBytes": 140,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/external-skills/snap_1/archive",
              "external": {
                "id": "ext_bro",
                "sourceKind": "skills_sh",
                "upstreamHost": "github",
                "owner": "backnotprop",
                "repo": "bro",
                "skillPath": "skills/bro",
                "trackMode": "pinned",
                "commitSha": "1111111111111111111111111111111111111111",
                "committedAt": "2026-07-04T12:00:00Z",
                "latestCommitSha": "a4c91f2deadbeef0000000000000000000000000",
                "latestCommittedAt": "2026-12-02T16:00:00Z",
                "latestContentHash": "ext-hash-2",
                "updatesBehind": 3,
                "updateAvailable": true
              }
            }
          ]
        }
        """
        model.vault.profileLock = try JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(lockJSON.utf8))

        let detailed = VaultCloudPopoverView.computeDetailedSummary(model: model)
        #expect(detailed == (total: 2, updates: 1, pushes: 1))

        let rows = VaultCloudPopoverView.buildSyncedRows(model: model)
        let broRow = try #require(rows.first { $0.id == "ext:ext_bro" })
        #expect(broRow.subtitle.contains("3 updates"))
        #expect(broRow.subtitle.contains("Updated Dec 2"))
        #expect(!broRow.subtitle.contains("a4c91f2"))

        let blogRow = try #require(rows.first { $0.id == "acfranzen/blog-writer" })
        #expect(blogRow.subtitle.contains("ready for v2"))
    }

    @Test("Reconciles identical disk hashes across .skill-lock.json entries, stale local vault.json cache, and duplicate copies")
    func exactHashReconciliationPreventsFalsePushAndPull() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-reconcile-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let claudeDir = tempHome.appendingPathComponent(".claude/skills")
        let simplyDir = agentsDir.appendingPathComponent("simply")
        let staleCacheDir = agentsDir.appendingPathComponent("acfranzen--visual-confirmation")
        let dupAgentsDir = agentsDir.appendingPathComponent("skillemetry")
        let dupClaudeDir = claudeDir.appendingPathComponent("skillemetry")
        try fm.createDirectory(at: simplyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: staleCacheDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dupAgentsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: dupClaudeDir, withIntermediateDirectories: true)

        try "---\nname: Simply\n---\n# Simply body\n".write(to: simplyDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Visual Confirmation\n---\n# Visual body\n".write(to: staleCacheDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Skillemetry\n---\n# Stale agents copy\n".write(to: dupAgentsDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Skillemetry\n---\n# Synced claude copy\n".write(to: dupClaudeDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Put `simply` in ~/.agents/.skill-lock.json (simulating old skills.sh install of user's own repo)
        let lockFile = tempHome.appendingPathComponent(".agents/.skill-lock.json")
        try """
        {
          "version": 3,
          "skills": {
            "simply": {
              "source": "acfranzen/skills",
              "sourceType": "github",
              "sourceUrl": "https://github.com/acfranzen/skills.git",
              "skillPath": "skills/simply/SKILL.md"
            }
          }
        }
        """.write(to: lockFile, atomically: true, encoding: .utf8)

        let simplyHash = VaultClient.computeCanonicalContentHash(at: simplyDir.path).contentHash
        let visualHash = VaultClient.computeCanonicalContentHash(at: staleCacheDir.path).contentHash
        let skillemetryHash = VaultClient.computeCanonicalContentHash(at: dupClaudeDir.path).contentHash

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_reconcile_test")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        try client.saveLocalState(VaultLocalState(
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            syncedSkills: [
                // Deliberately stale local cache hash for visual-confirmation
                "acfranzen--visual-confirmation": VaultSyncedSkillState(
                    origin: "vault",
                    vaultId: "acfranzen/visual-confirmation",
                    folderName: "acfranzen--visual-confirmation",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: "stale-pre-fix-hash-0000"
                ),
                "acfranzen--skillemetry": VaultSyncedSkillState(
                    origin: "vault",
                    vaultId: "acfranzen/skillemetry",
                    folderName: "acfranzen--skillemetry",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: "stale-pre-fix-hash-1111"
                )
            ]
        ))

        let model = AppModel(store: store, vaultClient: client)
        await model.refreshScan()
        let lockJSON = """
        {
          "profile": "default",
          "profileId": "prof_1",
          "lockRevision": 9,
          "updatedAt": "2026-12-03T12:00:00Z",
          "packs": [],
          "skills": [
            {
              "origin": "vault",
              "vaultId": "acfranzen/simply",
              "namespace": "acfranzen",
              "slug": "simply",
              "folderName": "acfranzen--simply",
              "skillId": "sk_simply",
              "versionId": "v_simply",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "\(simplyHash)",
              "fileCount": 1,
              "sizeBytes": 40,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/skills/acfranzen/simply/versions/v1/archive"
            },
            {
              "origin": "vault",
              "vaultId": "acfranzen/visual-confirmation",
              "namespace": "acfranzen",
              "slug": "visual-confirmation",
              "folderName": "acfranzen--visual-confirmation",
              "skillId": "sk_visual",
              "versionId": "v_visual",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "\(visualHash)",
              "fileCount": 1,
              "sizeBytes": 45,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/skills/acfranzen/visual-confirmation/versions/v1/archive"
            },
            {
              "origin": "vault",
              "vaultId": "acfranzen/skillemetry",
              "namespace": "acfranzen",
              "slug": "skillemetry",
              "folderName": "acfranzen--skillemetry",
              "skillId": "sk_skillemetry",
              "versionId": "v_skillemetry",
              "versionNumber": 1,
              "label": "v1",
              "contentHash": "\(skillemetryHash)",
              "fileCount": 1,
              "sizeBytes": 45,
              "downloadUrl": "https://skillvault.tiny-field-6a0f.workers.dev/v1/skills/acfranzen/skillemetry/versions/v1/archive"
            }
          ]
        }
        """
        model.vault.profileLock = try JSONDecoder().decode(VaultProfileLockResponse.self, from: Data(lockJSON.utf8))

        let summary = VaultCloudPopoverView.computeDetailedSummary(model: model)
        #expect(summary == (total: 3, updates: 0, pushes: 0))
    }

    @Test("Sources sidebar buckets (Vault, Custom, Community, Built-in & Plugins) sum to total skills and filter accurately")
    func sourcesSectionBucketsAndFiltering() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-sources-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let vaultDir = agentsDir.appendingPathComponent("acfranzen--fitz")
        let customDir = agentsDir.appendingPathComponent("my-custom")
        let communityDir = agentsDir.appendingPathComponent("bro")
        let builtInDir = tempHome.appendingPathComponent(".cursor/skills-cursor/cursor-builtin")
        try fm.createDirectory(at: vaultDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: customDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: communityDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: builtInDir, withIntermediateDirectories: true)

        try "---\nname: Fitz\n---\n# Fitz\n".write(to: vaultDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: My Custom\n---\n# Custom\n".write(to: customDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Bro\n---\n# Bro\n".write(to: communityDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try "---\nname: Cursor Builtin\n---\n# Builtin\n".write(to: builtInDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let lockFile = tempHome.appendingPathComponent(".agents/.skill-lock.json")
        try """
        {
          "version": 3,
          "skills": {
            "bro": {
              "source": "backnotprop/bro",
              "sourceType": "github",
              "sourceUrl": "https://github.com/backnotprop/bro.git",
              "skillPath": "skills/bro/SKILL.md"
            }
          }
        }
        """.write(to: lockFile, atomically: true, encoding: .utf8)

        let fitzHash = VaultClient.computeCanonicalContentHash(at: vaultDir.path).contentHash
        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_sources_test")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        try client.saveLocalState(VaultLocalState(
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            syncedSkills: [
                "acfranzen--fitz": VaultSyncedSkillState(
                    origin: "vault",
                    vaultId: "acfranzen/fitz",
                    folderName: "acfranzen--fitz",
                    versionNumber: 1,
                    label: "v1",
                    contentHash: fitzHash
                )
            ]
        ))

        let model = AppModel(store: store, vaultClient: client)
        await model.refreshScan()
        let broSkill = try #require(model.scanResult.skills.first { $0.slug == "bro" })
        for _ in 0..<40 where model.cachedVersionSummary(for: broSkill) == nil {
            try await Task.sleep(nanoseconds: 25_000_000)
        }

        let counts = model.originTierCounts
        #expect(counts.vault == 1)
        #expect(counts.unsavedLocal == 1)
        #expect(counts.tracked == 1)
        #expect(counts.builtIn == 1)
        #expect(counts.vault + counts.unsavedLocal + counts.tracked + counts.builtIn == model.uniqueSkillCount)
        #expect(model.navigationHeadline == (title: "All Skills", subtitle: "4 skills"))

        model.sidebarSelection = .unsavedLocal
        #expect(model.navigationHeadline.title == "Custom")
        #expect(model.flatCollapsedSkills.map(\.skill.slug) == ["my-custom"])

        model.sidebarSelection = .community
        #expect(model.navigationHeadline.title == "Community")
        #expect(model.flatCollapsedSkills.map(\.skill.slug) == ["bro"])

        model.sidebarSelection = .builtInAndPlugins
        #expect(model.navigationHeadline.title == "Built-in & Plugins")
        #expect(model.flatCollapsedSkills.map(\.skill.slug) == ["cursor-builtin"])
    }

    @Test("Sidebar filter switching across 180 skills stays under 15ms per switch")
    func sidebarFilterSwitchingIsInstant() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-perf-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let cursorBuiltInDir = tempHome.appendingPathComponent(".cursor/skills-cursor")
        try fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cursorBuiltInDir, withIntermediateDirectories: true)

        // Create 8 Vault skills, 12 Custom skills, 60 Community skills, and 100 Built-in skills (180 total)
        var syncedSkills: [String: VaultSyncedSkillState] = [:]
        var lockSkillsJson: [String] = []
        for i in 0..<8 {
            let folder = "acfranzen--vault-skill-\(i)"
            let dir = agentsDir.appendingPathComponent(folder)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try "---\nname: Vault Skill \(i)\n---\n# Body \(i)\n".write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            let h = VaultClient.computeCanonicalContentHash(at: dir.path).contentHash
            syncedSkills[folder] = VaultSyncedSkillState(
                origin: "vault",
                vaultId: "acfranzen/vault-skill-\(i)",
                folderName: folder,
                versionNumber: 1,
                label: "v1",
                contentHash: h
            )
        }
        for i in 0..<12 {
            let dir = agentsDir.appendingPathComponent("custom-skill-\(i)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try "---\nname: Custom Skill \(i)\n---\n# Custom \(i)\n".write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }
        for i in 0..<60 {
            let slug = "community-skill-\(i)"
            let dir = agentsDir.appendingPathComponent(slug)
            try fm.createDirectory(at: dir.appendingPathComponent("references"), withIntermediateDirectories: true)
            try "---\nname: Community Skill \(i)\n---\n# Community \(i)\n".write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
            // Add nested reference files to ensure non-Vault skills never trigger recursive disk walks on filter switch
            for j in 0..<5 {
                try "ref \(j)\n".write(to: dir.appendingPathComponent("references/ref-\(j).md"), atomically: true, encoding: .utf8)
            }
            lockSkillsJson.append("\"\(slug)\": {\"source\": \"owner/repo\", \"sourceType\": \"github\", \"skillPath\": \"skills/\(slug)/SKILL.md\"}")
        }
        for i in 0..<100 {
            let dir = cursorBuiltInDir.appendingPathComponent("builtin-skill-\(i)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try "---\nname: Builtin Skill \(i)\n---\n# Builtin \(i)\n".write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        }

        let lockFile = tempHome.appendingPathComponent(".agents/.skill-lock.json")
        try "{\"version\": 3, \"skills\": {\(lockSkillsJson.joined(separator: ","))}}".write(to: lockFile, atomically: true, encoding: .utf8)

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_perf_test")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        try client.saveLocalState(VaultLocalState(
            accountHandle: "acfranzen",
            defaultNamespace: "acfranzen",
            repoLinked: true,
            githubRepo: "acfranzen/skillvault",
            syncedSkills: syncedSkills
        ))

        let model = AppModel(store: store, vaultClient: client)
        await model.refreshScan()

        // Prime initial cache once
        _ = model.originTierCounts

        let selections: [SidebarSelection] = [
            .vaultCloud, .all, .builtInAndPlugins, .community, .unsavedLocal, .all,
            .vaultCloud, .builtInAndPlugins, .community, .all
        ]
        let start = ContinuousClock.now
        for sel in selections {
            model.sidebarSelection = sel
            _ = model.originTierCounts
            _ = model.navigationHeadline
            _ = model.cachedToolbarVaultSummary {
                VaultCloudPopoverView.computeDetailedSummary(model: model)
            }
            for item in model.flatCollapsedSkills.prefix(24) {
                _ = model.originTier(for: item.skill)
                _ = model.displayOriginLabel(for: item.skill)
            }
        }
        let elapsed = ContinuousClock.now - start
        let totalMs = Double(elapsed.components.seconds) * 1000.0 + Double(elapsed.components.attoseconds) / 1e15
        let avgMs = totalMs / Double(selections.count)
        #expect(avgMs < 15.0, "Expected <15ms avg per sidebar switch across 180 skills, got \(String(format: "%.2f", avgMs))ms")
    }
}
