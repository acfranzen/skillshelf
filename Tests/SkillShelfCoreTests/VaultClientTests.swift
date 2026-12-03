import Foundation
import Testing
@testable import SkillShelfCore

private final class MockVaultURLProtocol: URLProtocol, @unchecked Sendable {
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

private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [MockVaultURLProtocol.self]
    return URLSession(configuration: config)
}

@Suite("SkillVault Native Client & Namespace Migration", .serialized)
struct VaultClientTests {

    @Test("Parses <ns>--<slug> folder names and stamps SKILL.md frontmatter cleanly")
    func namespaceAndFrontmatterHelpers() {
        let parsed = VaultNamespaceHelper.parseFolderName("realie--blog-writer")
        #expect(parsed?.namespace == "realie")
        #expect(parsed?.slug == "blog-writer")
        #expect(VaultNamespaceHelper.parseFolderName("legacy-skill") == nil)

        let raw = """
        ---
        name: Blog Writer
        description: Drafts Realie launch posts
        ---
        # Body
        Keep verbatim.
        """
        let stamped = VaultNamespaceHelper.stampFrontmatter(
            raw,
            vaultId: "realie/blog-writer",
            version: "v2",
            contentHash: "4b227777d4dd1fc6"
        )
        #expect(stamped.contains("name: Blog Writer"))
        #expect(stamped.contains("description: Drafts Realie launch posts"))
        #expect(stamped.contains("vault_id: \"realie/blog-writer\""))
        #expect(stamped.contains("version: \"v2\""))
        #expect(stamped.contains("content_hash: \"4b227777d4dd1fc6\""))
        #expect(stamped.contains("# Body\nKeep verbatim."))
    }

    @Test("Migrates legacy un-namespaced skill atomically and re-points harness symlinks")
    func migrateLegacySkill() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-mig-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let agentsDir = tempHome.appendingPathComponent(".agents/skills")
        let legacyDir = agentsDir.appendingPathComponent("blog-writer")
        let claudeDir = tempHome.appendingPathComponent(".claude/skills")
        let geminiConfigDir = tempHome.appendingPathComponent(".gemini/config/skills")
        let repoClaudeDir = tempHome.appendingPathComponent("realie-blog/.claude/skills")
        try fm.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: geminiConfigDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: repoClaudeDir, withIntermediateDirectories: true)

        try "---\nname: Blog Writer\n---\n# Legacy\n".write(
            to: legacyDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let claudeOldLink = claudeDir.appendingPathComponent("blog-writer").path
        let geminiOldLink = geminiConfigDir.appendingPathComponent("blog-writer").path
        let repoOldLink = repoClaudeDir.appendingPathComponent("blog-writer").path
        try fm.createSymbolicLink(atPath: claudeOldLink, withDestinationPath: legacyDir.path)
        try fm.createSymbolicLink(atPath: geminiOldLink, withDestinationPath: legacyDir.path)
        try fm.createSymbolicLink(atPath: repoOldLink, withDestinationPath: legacyDir.path)

        let result = try VaultNamespaceHelper.migrateLegacySkillToNamespaced(
            slug: "blog-writer",
            namespace: "realie",
            store: store
        )

        #expect(result.newFolderName == "realie--blog-writer")
        #expect(result.vaultId == "realie/blog-writer")
        #expect(!fm.fileExists(atPath: legacyDir.path))
        #expect(fm.fileExists(atPath: result.newPath))

        let newSkillMd = try String(
            contentsOfFile: (result.newPath as NSString).appendingPathComponent("SKILL.md"),
            encoding: .utf8
        )
        #expect(newSkillMd.contains("vault_id: \"realie/blog-writer\""))

        for (dir, oldLink) in [(claudeDir, claudeOldLink), (geminiConfigDir, geminiOldLink), (repoClaudeDir, repoOldLink)] {
            let newLink = dir.appendingPathComponent("realie--blog-writer").path
            #expect(!fm.fileExists(atPath: oldLink))
            let dest = try fm.destinationOfSymbolicLink(atPath: newLink)
            #expect(dest == result.newPath)
        }
    }

    @Test("Runs OAuth exchange, publish conflict handling, pack subscribe, and lockfile sync with backup")
    func clientRoundTrip() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-rt-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore()
        let session = makeMockSession()
        let client = VaultClient(store: store, tokenStore: tokenStore, session: session)

        // Prepare a valid .zip snapshot representing remote v2
        let remoteSeedDir = tempHome.appendingPathComponent("remote-seed")
        try fm.createDirectory(at: remoteSeedDir, withIntermediateDirectories: true)
        try "---\nname: Blog Writer\n---\n# Remote v2\n".write(
            to: remoteSeedDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let (remoteV2Zip, _) = ZipArchiveWriter.buildZipData(
            fromSources: [(dirPath: remoteSeedDir.path, prefixDirName: nil)]
        )
        let (remoteV2Hash, _) = VaultClient.computeCanonicalContentHash(at: remoteSeedDir.path)

        var shouldReturnConflict = true

        MockVaultURLProtocol.handler = { req in
            let url = req.url!
            let path = url.path
            func respond(_ status: Int, json: [String: Any]) throws -> (HTTPURLResponse, Data) {
                let data = try JSONSerialization.data(withJSONObject: json)
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (resp, data)
            }

            if path == "/auth/exchange" {
                return try respond(200, json: [
                    "token": "sv_mac_keychain_token_123",
                    "tokenId": "01JTOK",
                    "tokenPrefix": "sv_mac_keyc",
                    "scopes": ["*"],
                    "namespace": "acfranzen",
                    "repoLinked": true
                ])
            }

            if path == "/v1/me" {
                #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sv_mac_keychain_token_123")
                return try respond(200, json: [
                    "user": ["id": "01JUSER", "handle": "acfranzen", "email": "alice@realie.ai"],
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
                    "token": [
                        "id": "01JTOK",
                        "name": "SkillShelf.app",
                        "prefix": "sv_mac_keyc",
                        "scopes": ["*"]
                    ]
                ])
            }

            if path == "/v1/skills/acfranzen/blog-writer" && req.httpMethod == "GET" {
                return try respond(404, json: ["error": ["code": "skill_not_found", "message": "Not found"]])
            }

            if path == "/v1/skills/acfranzen/blog-writer/versions" && req.httpMethod == "POST" {
                if shouldReturnConflict {
                    shouldReturnConflict = false
                    return try respond(409, json: [
                        "error": [
                            "code": "conflict",
                            "message": "Latest version is v2",
                            "details": [
                                "latestVersion": "v2",
                                "latestVersionNumber": 2,
                                "latestContentHash": remoteV2Hash
                            ]
                        ]
                    ])
                }
                return try respond(201, json: [
                    "skill": [
                        "id": "01JSK",
                        "vaultId": "acfranzen/blog-writer",
                        "folderName": "acfranzen--blog-writer",
                        "namespace": "acfranzen",
                        "slug": "blog-writer",
                        "storageMode": "github"
                    ],
                    "version": [
                        "id": "01JVER3",
                        "versionNumber": 3,
                        "label": "v3",
                        "contentHash": String(repeating: "c", count: 64),
                        "gitCommitSha": String(repeating: "a", count: 40),
                        "fileCount": 1,
                        "sizeBytes": 128,
                        "publishedAt": "2026-12-01T18:00:00.000Z"
                    ]
                ])
            }

            if path == "/v1/profiles/default/lock" {
                return try respond(200, json: [
                    "profile": "default",
                    "profileId": "01JPROF",
                    "lockRevision": 4,
                    "updatedAt": "2026-12-01T18:00:00.000Z",
                    "packs": [[
                        "packId": "01JPACK",
                        "vaultId": "realie/marketing",
                        "pinnedReleaseId": "01JREL",
                        "pinnedRelease": "v2",
                        "pinnedReleaseNumber": 2,
                        "trackChannel": "default",
                        "latestRelease": "v3",
                        "latestReleaseNumber": 3,
                        "updateAvailable": true,
                        "subscribedAt": "2026-12-01T17:00:00.000Z"
                    ]],
                    "skills": [[
                        "vaultId": "acfranzen/blog-writer",
                        "namespace": "acfranzen",
                        "slug": "blog-writer",
                        "folderName": "acfranzen--blog-writer",
                        "skillId": "01JSK",
                        "versionId": "01JVER2",
                        "versionNumber": 2,
                        "label": "v2",
                        "contentHash": remoteV2Hash,
                        "gitCommitSha": String(repeating: "b", count: 40),
                        "fileCount": 1,
                        "sizeBytes": remoteV2Zip.count,
                        "sourcePack": "realie/marketing",
                        "downloadUrl": "https://vault.test/v1/skills/acfranzen/blog-writer/versions/v2/archive"
                    ]]
                ])
            }

            if path == "/v1/skills/acfranzen/blog-writer/versions/v2/archive" {
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: [
                        "Content-Type": "application/zip",
                        "X-SkillVault-Content-Hash": remoteV2Hash
                    ]
                )!
                return (resp, remoteV2Zip)
            }

            return try respond(404, json: ["error": ["code": "not_found", "message": path]])
        }

        // 1. Browser login URL targets skillshelf://auth deep link
        let loginUrl = client.browserLoginURL(baseUrl: "https://vault.test", state: "st123")
        #expect(loginUrl?.absoluteString.contains("redirect_uri=skillshelf://auth") == true)

        // 2. Exchange one-time code -> saves token to tokenStore
        let exchanged = try await client.exchangeAuthCode("svc_one_time_code", baseUrl: "https://vault.test")
        #expect(exchanged.token == "sv_mac_keychain_token_123")
        #expect(tokenStore.loadToken(account: "default") == "sv_mac_keychain_token_123")

        // 3. loginStatus populates vault.json
        let me = try await client.loginStatus()
        #expect(me.user.handle == "acfranzen")
        let savedState = client.loadLocalState()
        #expect(savedState.repoLinked == true)
        #expect(savedState.githubRepo == "acfranzen/skillvault")

        // 4. Local draft publish -> first attempt hits typed 409 Conflict; force succeeds
        let localDir = tempHome.appendingPathComponent(".agents/skills/acfranzen--blog-writer")
        try fm.createDirectory(at: localDir, withIntermediateDirectories: true)
        try "---\nname: Blog Writer\n---\n# Local draft\n".write(
            to: localDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        var sawConflict = false
        do {
            _ = try await client.publishVersion(
                skillDir: localDir.path,
                slug: "blog-writer",
                namespace: "acfranzen",
                note: "My draft"
            )
        } catch VaultClientError.conflict(let info, _) {
            sawConflict = true
            #expect(info.latestVersion == "v2")
        }
        #expect(sawConflict)

        let forced = try await client.publishVersion(
            skillDir: localDir.path,
            slug: "blog-writer",
            namespace: "acfranzen",
            note: "Keep mine",
            force: true
        )
        #expect(forced.version.label == "v3")

        // 5. Sync profile lock -> pulls v2, backs up local draft, updates vault.json packs
        let report = try await client.syncProfileLock(profile: "default")
        #expect(report.synced == ["acfranzen/blog-writer@v2"])

        let syncedMd = try String(contentsOf: localDir.appendingPathComponent("SKILL.md"), encoding: .utf8)
        #expect(syncedMd.contains("# Remote v2"))
        // Extracted verbatim so local contentHash matches the remote snapshot hash on subsequent syncs.
        #expect(VaultClient.computeCanonicalContentHash(at: localDir.path).contentHash == remoteV2Hash)

        let finalState = client.loadLocalState()
        #expect(finalState.subscribedPacks.first?.vaultId == "realie/marketing")
        #expect(finalState.subscribedPacks.first?.hasUpdate == true)

        // Second sync skips unchanged skill
        let report2 = try await client.syncProfileLock(profile: "default")
        #expect(report2.synced.isEmpty)
        #expect(report2.skipped == ["acfranzen/blog-writer@v2"])
    }

    @Test("Lists suggested GitHub repos, links with syncOnLink import, and creates 1-click pack share links")
    func gitHubReposAndPackShare() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-ux-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_ux_token")
        let session = makeMockSession()
        let client = VaultClient(store: store, tokenStore: tokenStore, session: session)
        try client.saveLocalState(VaultLocalState(baseUrl: "https://vault.test", accountHandle: "acfranzen", defaultNamespace: "acfranzen"))

        var sawSyncOnLink = false

        MockVaultURLProtocol.handler = { req in
            let url = req.url!
            let path = url.path
            func respond(_ status: Int, json: [String: Any]) throws -> (HTTPURLResponse, Data) {
                let data = try JSONSerialization.data(withJSONObject: json)
                let resp = HTTPURLResponse(
                    url: url,
                    statusCode: status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
                )!
                return (resp, data)
            }

            if path == "/v1/github/repos" && req.httpMethod == "GET" {
                return try respond(200, json: [
                    "repos": [
                        [
                            "owner": "acfranzen",
                            "repo": "skills",
                            "fullName": "acfranzen/skills",
                            "defaultBranch": "main",
                            "visibility": "private",
                            "description": "My personal agent skills",
                            "htmlUrl": "https://github.com/acfranzen/skills",
                            "updatedAt": "2026-12-01T18:00:00Z",
                            "suggestedSkillsRepo": true
                        ],
                        [
                            "owner": "acfranzen",
                            "repo": "dotfiles",
                            "fullName": "acfranzen/dotfiles",
                            "defaultBranch": "main",
                            "visibility": "public",
                            "description": NSNull(),
                            "htmlUrl": "https://github.com/acfranzen/dotfiles",
                            "updatedAt": "2026-11-20T12:00:00Z",
                            "suggestedSkillsRepo": false
                        ]
                    ]
                ])
            }

            if path == "/v1/namespaces/acfranzen/repo" && req.httpMethod == "POST" {
                var bodyData = req.httpBody
                if bodyData == nil, let stream = req.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var collected = Data()
                    var buf = [UInt8](repeating: 0, count: 4096)
                    while stream.hasBytesAvailable {
                        let read = stream.read(&buf, maxLength: buf.count)
                        if read <= 0 { break }
                        collected.append(buf, count: read)
                    }
                    bodyData = collected
                }
                if let body = bodyData,
                   let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                   obj["syncOnLink"] as? Bool == true {
                    sawSyncOnLink = true
                }
                return try respond(200, json: [
                    "namespace": "acfranzen",
                    "storageMode": "github",
                    "linked": true,
                    "created": false,
                    "githubOwner": "acfranzen",
                    "githubRepo": "skills",
                    "githubBranch": "main",
                    "githubVisibility": "private",
                    "htmlUrl": "https://github.com/acfranzen/skills",
                    "importedSkills": [
                        ["slug": "blog-writer", "vaultId": "acfranzen/blog-writer", "version": "v1", "status": "imported"]
                    ]
                ])
            }

            if path == "/v1/packs/acfranzen/core/invites" && req.httpMethod == "POST" {
                return try respond(201, json: [
                    "id": "01JINV",
                    "vaultId": "acfranzen/core",
                    "role": "subscriber",
                    "inviteToken": "svi_share_123",
                    "command": "skillvault pack add --invite svi_share_123",
                    "expiresAt": "2026-12-15T18:00:00.000Z"
                ])
            }

            return try respond(404, json: ["error": ["code": "not_found", "message": path]])
        }

        let repos = try await client.listGitHubRepos()
        #expect(repos.count == 2)
        #expect(repos.first?.fullName == "acfranzen/skills")
        #expect(repos.first?.suggestedSkillsRepo == true)

        let linked = try await client.linkOrCreateRepo(
            namespace: "acfranzen",
            owner: "acfranzen",
            repo: "skills",
            visibility: "private",
            create: false,
            syncOnLink: true
        )
        #expect(sawSyncOnLink == true)
        #expect(linked.importedSkills?.count == 1)
        #expect(linked.importedSkills?.first?.vaultId == "acfranzen/blog-writer")

        let share = try await client.sharePack(namespace: "acfranzen", slug: "core")
        #expect(share.inviteToken == "svi_share_123")
        #expect(share.vaultId == "acfranzen/core")
    }

    @Test("External skills: add, update trackMode, sync to plain folder with provenance, and remove")
    func externalSkillManifestLifecycle() async throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("skillshelf-vault-ext-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tempHome) }

        let store = ShelfStore(userHome: tempHome.path)
        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_test_ext")
        let client = VaultClient(store: store, tokenStore: tokenStore, session: makeMockSession())
        try client.saveLocalState(VaultLocalState(baseUrl: "https://vault.test"))

        // Build a real valid zip for an external skill
        let srcDir = (store.userHome as NSString).appendingPathComponent("ext-src")
        try fm.createDirectory(atPath: srcDir, withIntermediateDirectories: true)
        try "---\nname: Bro\ndescription: Plain English\n---\n# Bro\n"
            .write(toFile: (srcDir as NSString).appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let (expectedHash, _) = VaultClient.computeCanonicalContentHash(at: srcDir)
        let (zipData, _) = ZipArchiveWriter.buildZipData(fromSources: [(dirPath: srcDir, prefixDirName: nil)])

        let extEntryJson: [String: Any] = [
            "origin": "external",
            "vaultId": "emil/bro",
            "namespace": "emil",
            "slug": "bro",
            "folderName": "bro",
            "skillId": "01JEXT1",
            "versionId": "01JSNAP1",
            "versionNumber": 1,
            "label": "abc1234",
            "contentHash": expectedHash,
            "gitCommitSha": "abc1234567890abc1234567890abc1234567890a",
            "fileCount": 1,
            "sizeBytes": zipData.count,
            "downloadUrl": "https://vault.test/v1/external-skills/01JSNAP1/archive",
            "external": [
                "id": "01JEXT1",
                "sourceKind": "skills_sh",
                "upstreamHost": "github",
                "owner": "emil",
                "repo": "skills",
                "skillPath": "skills/bro",
                "trackMode": "auto",
                "commitSha": "abc1234567890abc1234567890abc1234567890a",
                "treeHash": "1111222233334444555566667777888899990000",
                "updateAvailable": false
            ]
        ]

        var currentSkills: [[String: Any]] = [extEntryJson]

        func respond(_ req: URLRequest, _ status: Int, json obj: Any) throws -> (HTTPURLResponse, Data) {
            let data = try JSONSerialization.data(withJSONObject: obj)
            let res = HTTPURLResponse(
                url: req.url!,
                statusCode: status,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            return (res, data)
        }

        MockVaultURLProtocol.handler = { req in
            let path = req.url?.path ?? ""

            if path == "/v1/profiles/default/external-skills" && req.httpMethod == "POST" {
                return try respond(req, 201, json: [
                    "externalSkill": extEntryJson,
                    "lock": [
                        "profile": "default",
                        "profileId": "01JPROF",
                        "lockRevision": 2,
                        "updatedAt": "2026-12-02T15:00:00Z",
                        "packs": [],
                        "skills": currentSkills
                    ]
                ])
            }

            if path == "/v1/profiles/default/external-skills/01JEXT1" && req.httpMethod == "PATCH" {
                var patched = extEntryJson
                var ext = patched["external"] as! [String: Any]
                ext["trackMode"] = "pinned"
                patched["external"] = ext
                currentSkills = [patched]
                return try respond(req, 200, json: [
                    "externalSkill": patched,
                    "lock": [
                        "profile": "default",
                        "profileId": "01JPROF",
                        "lockRevision": 3,
                        "updatedAt": "2026-12-02T15:01:00Z",
                        "packs": [],
                        "skills": currentSkills
                    ]
                ])
            }

            if path == "/v1/profiles/default/lock" && req.httpMethod == "GET" {
                return try respond(req, 200, json: [
                    "profile": "default",
                    "profileId": "01JPROF",
                    "lockRevision": 3,
                    "updatedAt": "2026-12-02T15:01:00Z",
                    "packs": [],
                    "skills": currentSkills
                ])
            }

            if path == "/v1/external-skills/01JSNAP1/archive" && req.httpMethod == "GET" {
                let res = HTTPURLResponse(
                    url: req.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: [
                        "Content-Type": "application/zip",
                        "X-SkillVault-Content-Hash": expectedHash
                    ]
                )!
                return (res, zipData)
            }

            if path == "/v1/profiles/default/update" && req.httpMethod == "POST" {
                return try respond(req, 200, json: [
                    "profile": "default",
                    "applied": false,
                    "hasUpdates": true,
                    "lockRevision": 3,
                    "packUpdates": [],
                    "skillChanges": [],
                    "externalUpdates": [
                        [
                            "id": "01JEXT1",
                            "vaultId": "emil/bro",
                            "trackMode": "pinned",
                            "status": "update_available",
                            "fromCommitSha": "abc1234",
                            "toCommitSha": "def5678",
                            "fromContentHash": expectedHash,
                            "toContentHash": "ffff"
                        ]
                    ]
                ])
            }

            if path == "/v1/profiles/default/external-skills/01JEXT1" && req.httpMethod == "DELETE" {
                currentSkills = []
                return try respond(req, 200, json: [
                    "removed": "01JEXT1",
                    "lockRevision": 4,
                    "lock": [
                        "profile": "default",
                        "profileId": "01JPROF",
                        "lockRevision": 4,
                        "updatedAt": "2026-12-02T15:02:00Z",
                        "packs": [],
                        "skills": []
                    ]
                ])
            }

            return try respond(req, 404, json: ["error": ["code": "not_found", "message": path]])
        }

        // 1. Add external skill
        let added = try await client.addExternalSkill(
            VaultAddExternalSkillRequest(
                sourceKind: "skills_sh",
                upstreamHost: "github",
                owner: "emil",
                repo: "skills",
                skillPath: "skills/bro",
                slug: "bro",
                trackMode: "auto"
            )
        )
        #expect(added.externalSkill?.vaultId == "emil/bro")
        #expect(added.externalSkill?.folderName == "bro")
        #expect(added.externalSkill?.isExternal == true)

        // 2. Patch track mode to pinned
        let patched = try await client.updateExternalSkill(id: "01JEXT1", trackMode: "pinned")
        #expect(patched.externalSkill?.external?.trackMode == "pinned")

        // 3. Sync profile downloads into plain ~/.agents/skills/bro and writes provenance + .skill-lock.json
        let sync1 = try await client.syncProfileLock()
        #expect(sync1.synced == ["emil/bro@abc1234"])
        let syncedMd = (store.userHome as NSString).appendingPathComponent(".agents/skills/bro/SKILL.md")
        #expect(FileManager.default.fileExists(atPath: syncedMd))

        let lockClient = SkillsShClient(store: store)
        let lockEntry = lockClient.lockEntry(for: "bro")
        #expect(lockEntry?.source == "emil/skills")
        #expect(lockEntry?.skillPath == "skills/bro/SKILL.md")

        let versionIndex = SkillVersionStore(store: store).loadIndex()
        #expect(versionIndex.skills["bro"]?.provenance.kind == .skillsSh)

        // 4. Second sync skips already-matching folder without re-downloading
        let sync2 = try await client.syncProfileLock()
        #expect(sync2.skipped == ["emil/bro@abc1234"])
        #expect(sync2.synced.isEmpty)

        // 5. Update check decodes externalUpdates
        let updates = try await client.checkPackUpdates(apply: false, includeExternal: true)
        #expect(updates.hasUpdates == true)
        #expect(updates.externalUpdates?.first?.status == "update_available")

        // 6. Remove external skill and mirror-prune plain folder cleanly
        let removed = try await client.removeExternalSkill(id: "01JEXT1")
        #expect(removed.removed == "01JEXT1")
        let sync3 = try await client.syncProfileLock(mirror: true)
        #expect(sync3.pruned == ["bro"])
        #expect(!FileManager.default.fileExists(atPath: syncedMd))
    }
}
