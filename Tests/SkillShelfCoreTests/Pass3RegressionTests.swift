import Foundation
import Testing
@testable import SkillShelfCore

private final class Pass3MockURLProtocol: URLProtocol, @unchecked Sendable {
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

private func makePass3MockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Pass3MockURLProtocol.self]
    return URLSession(configuration: config)
}

/// Builds a minimal stored (method 0) ZIP archive with custom entry name and Unix external attributes.
private func makeCraftedZip(entryName: Data, payload: Data, externalAttrs: UInt32 = 0) -> Data {
    func append16(_ buf: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { buf.append(contentsOf: $0) }
    }
    func append32(_ buf: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { buf.append(contentsOf: $0) }
    }

    var local = Data()
    append32(&local, 0x04034b50)
    append16(&local, 20)
    append16(&local, 0x0800)
    append16(&local, 0) // store
    append16(&local, 0)
    append16(&local, 0)
    append32(&local, 0)
    append32(&local, UInt32(payload.count))
    append32(&local, UInt32(payload.count))
    append16(&local, UInt16(entryName.count))
    append16(&local, 0)
    local.append(entryName)
    local.append(payload)

    var central = Data()
    append32(&central, 0x02014b50)
    append16(&central, (3 << 8) | 20) // Unix made-by
    append16(&central, 20)
    append16(&central, 0x0800)
    append16(&central, 0)
    append16(&central, 0)
    append16(&central, 0)
    append32(&central, 0)
    append32(&central, UInt32(payload.count))
    append32(&central, UInt32(payload.count))
    append16(&central, UInt16(entryName.count))
    append16(&central, 0)
    append16(&central, 0)
    append16(&central, 0)
    append16(&central, 0)
    append32(&central, externalAttrs)
    append32(&central, 0)
    central.append(entryName)

    var eocd = Data()
    append32(&eocd, 0x06054b50)
    append16(&eocd, 0)
    append16(&eocd, 0)
    append16(&eocd, 1)
    append16(&eocd, 1)
    append32(&eocd, UInt32(central.count))
    append32(&eocd, UInt32(local.count))
    append16(&eocd, 0)

    var archive = Data()
    archive.append(local)
    archive.append(central)
    archive.append(eocd)
    return archive
}

@Suite("Pass-3 Core Security & Reliability Regressions", .serialized)
struct Pass3RegressionTests {

    private func makeSandbox() throws -> (root: String, store: ShelfStore) {
        let rawRoot = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-pass3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(atPath: rawRoot, withIntermediateDirectories: true)
        let root = ShelfStore.resolveRealPath(rawRoot)
        let store = ShelfStore(userHome: root, skillemetryHome: "\(root)/.skillemetry")
        return (root, store)
    }

    // MARK: - Bug #1: ZIP Slip & Symlink Rejection

    @Test("ZipArchiveWriter.validateZipEntries rejects Zip Slip, absolute paths, NUL bytes, symlinks, FIFOs, and size limits")
    func zipValidationRejectsMaliciousArchives() throws {
        let traversalZip = makeCraftedZip(entryName: Data("../escape.txt".utf8), payload: Data("pwn".utf8))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(traversalZip)
        }

        let nestedTraversalZip = makeCraftedZip(entryName: Data("sub/../../escape.txt".utf8), payload: Data("pwn".utf8))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(nestedTraversalZip)
        }

        let absoluteZip = makeCraftedZip(entryName: Data("/etc/passwd".utf8), payload: Data("pwn".utf8))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(absoluteZip)
        }

        let backslashZip = makeCraftedZip(entryName: Data("\\evil.txt".utf8), payload: Data("pwn".utf8))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(backslashZip)
        }

        let nulZip = makeCraftedZip(entryName: Data([0x53, 0x4b, 0x00, 0x2e, 0x6d, 0x64]), payload: Data("x".utf8))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(nulZip)
        }

        // Unix symlink: S_IFLNK = 0o120000 in upper 16 bits of external attributes
        let symlinkAttrs: UInt32 = (0o120777 << 16)
        let symlinkZip = makeCraftedZip(entryName: Data("link-to-ssh".utf8), payload: Data("/etc/hosts".utf8), externalAttrs: symlinkAttrs)
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(symlinkZip)
        }

        // Unix FIFO: S_IFIFO = 0o010000
        let fifoAttrs: UInt32 = (0o010644 << 16)
        let fifoZip = makeCraftedZip(entryName: Data("pipe".utf8), payload: Data(), externalAttrs: fifoAttrs)
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(fifoZip)
        }

        // Uncompressed size limit
        let bigZip = makeCraftedZip(entryName: Data("SKILL.md".utf8), payload: Data(repeating: 0x41, count: 2048))
        #expect(throws: ZipValidationError.self) {
            try ZipArchiveWriter.validateZipEntries(bigZip, maxFiles: 10, maxTotalUncompressedBytes: 1024)
        }

        // Valid regular Unix file passes
        let regularAttrs: UInt32 = (0o100644 << 16)
        let validZip = makeCraftedZip(entryName: Data("SKILL.md".utf8), payload: Data("# OK".utf8), externalAttrs: regularAttrs)
        try ZipArchiveWriter.validateZipEntries(validZip)
    }

    // MARK: - Bug #3: Bearer Token Host & HTTPS Guard

    @Test("VaultClient withholds Bearer token on third-party HTTPS hosts and rejects plaintext HTTP downloads")
    func vaultClientBearerTokenHostGuard() async throws {
        let (root, store) = try makeSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_secret_bearer_token")
        let client = VaultClient(store: store, tokenStore: tokenStore, session: makePass3MockSession())
        try client.saveLocalState(VaultLocalState(baseUrl: "https://vault.test"))

        // Build valid zip
        let srcDir = "\(root)/src-skill"
        try FileManager.default.createDirectory(atPath: srcDir, withIntermediateDirectories: true)
        try "---\nname: Demo\n---\n# Demo\n".write(toFile: "\(srcDir)/SKILL.md", atomically: true, encoding: .utf8)
        let (expectedHash, _) = VaultClient.computeCanonicalContentHash(at: srcDir)
        let (zipData, _) = ZipArchiveWriter.buildZipData(fromSources: [(dirPath: srcDir, prefixDirName: nil)])

        var seenAuthByHost: [String: String?] = [:]
        Pass3MockURLProtocol.handler = { req in
            let url = req.url!
            seenAuthByHost[url.host ?? ""] = req.value(forHTTPHeaderField: "Authorization")
            let resp = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["X-SkillVault-Content-Hash": expectedHash]
            )!
            return (resp, zipData)
        }

        // 1. Third-party HTTPS URL succeeds WITHOUT leaking Authorization header
        let thirdPartyEntry = VaultLockSkillEntry(
            origin: "external",
            vaultId: "acme/demo",
            namespace: "acme",
            slug: "demo",
            folderName: "demo",
            contentHash: expectedHash,
            downloadUrl: "https://cdn.thirdparty.example/skills/demo.zip"
        )
        _ = try await client.pullExternalSkill(entry: thirdPartyEntry)
        #expect(seenAuthByHost["cdn.thirdparty.example"] == Optional<String>.none)

        // 2. Same-origin HTTPS URL DOES receive Bearer token
        let sameOriginEntry = VaultLockSkillEntry(
            origin: "external",
            vaultId: "acme/demo2",
            namespace: "acme",
            slug: "demo2",
            folderName: "demo2",
            contentHash: expectedHash,
            downloadUrl: "https://vault.test/v1/external-skills/demo2/archive"
        )
        _ = try await client.pullExternalSkill(entry: sameOriginEntry)
        #expect(seenAuthByHost["vault.test"] == "Bearer sv_secret_bearer_token")

        // 3. Plaintext HTTP URL when baseUrl is HTTPS is rejected before network send
        let plaintextEntry = VaultLockSkillEntry(
            origin: "external",
            vaultId: "acme/evil",
            namespace: "acme",
            slug: "evil",
            folderName: "evil",
            contentHash: expectedHash,
            downloadUrl: "http://evil.example/archive.zip"
        )
        await #expect(throws: VaultClientError.self) {
            _ = try await client.pullExternalSkill(entry: plaintextEntry)
        }
        #expect(seenAuthByHost["evil.example"] == nil)
    }

    // MARK: - Bug #12: signOut removes vault-credentials.json

    @Test("VaultClient.signOut deletes ~/.skillemetry/vault-credentials.json and clears activeToken")
    func vaultSignOutDeletesCredentialsFile() throws {
        let (root, store) = try makeSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        try store.ensureDirs()
        let creds = VaultCredentialsFile(
            baseUrl: "https://vault.test",
            token: "sv_cli_token_xyz",
            handle: "alice",
            namespace: "alice"
        )
        let data = try JSONEncoder().encode(creds)
        try ZipArchiveWriter.writeDataAtomically(data, to: store.vaultCredentialsPath)

        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_kc_token_xyz")
        let client = VaultClient(store: store, tokenStore: tokenStore)
        #expect(FileManager.default.fileExists(atPath: store.vaultCredentialsPath))
        #expect(client.activeToken() == "sv_kc_token_xyz")

        try client.signOut()
        #expect(!FileManager.default.fileExists(atPath: store.vaultCredentialsPath))
        #expect(client.activeToken() == nil)
    }

    // MARK: - Bug #5 & #6: Preserve cache/env regular files & skip .git files uniformly

    @Test("Store copy, Scanner fingerprint, canonical hash, and ZipArchive preserve cache/env regular files while skipping ignored dirs and .git files")
    func preserveCacheAndEnvRegularFiles() throws {
        let (root, _) = try makeSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }

        let src = "\(root)/skill-src"
        let dst = "\(root)/skill-dst"
        try fm.createDirectory(atPath: "\(src)/.cache", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: "\(src)/node_modules/pkg", withIntermediateDirectories: true)
        try "---\nname: cache-skill\n---\n# Skill\n".write(toFile: "\(src)/SKILL.md", atomically: true, encoding: .utf8)
        try "# Cache Strategy\n".write(toFile: "\(src)/cache-strategy.md", atomically: true, encoding: .utf8)
        try "#!/bin/sh\necho clear\n".write(toFile: "\(src)/clear-cache.sh", atomically: true, encoding: .utf8)
        try "API_MODE=local\n".write(toFile: "\(src)/.env", atomically: true, encoding: .utf8)
        try "gitdir: /tmp/worktree\n".write(toFile: "\(src)/.git", atomically: true, encoding: .utf8)
        try "ignored-cache-blob".write(toFile: "\(src)/.cache/blob.bin", atomically: true, encoding: .utf8)
        try "ignored-dep".write(toFile: "\(src)/node_modules/pkg/index.js", atomically: true, encoding: .utf8)

        // 1. Copy dereferencing symlinks preserves regular files named cache-strategy.md, clear-cache.sh, .env
        try ShelfStore.copyDirectoryDereferencingSymlinks(from: src, to: dst)
        #expect(fm.fileExists(atPath: "\(dst)/SKILL.md"))
        #expect(fm.fileExists(atPath: "\(dst)/cache-strategy.md"))
        #expect(fm.fileExists(atPath: "\(dst)/clear-cache.sh"))
        #expect(fm.fileExists(atPath: "\(dst)/.env"))
        #expect(!fm.fileExists(atPath: "\(dst)/.git"))
        #expect(!fm.fileExists(atPath: "\(dst)/.cache"))
        #expect(!fm.fileExists(atPath: "\(dst)/node_modules"))

        // 2. Scanner fingerprint counts all 4 regular files (and excludes .git/.cache/node_modules)
        let fpSrc = SkillScanner.computeDirectoryFingerprint(at: src)
        let fpDst = SkillScanner.computeDirectoryFingerprint(at: dst)
        #expect(fpSrc.fileCount == 4)
        #expect(fpSrc.contentHash == fpDst.contentHash)

        // 3. Vault canonical hash and ZipArchiveWriter agree on file count (4) and skip .git file
        let (hashSrc, countSrc) = VaultClient.computeCanonicalContentHash(at: src)
        let (hashDst, countDst) = VaultClient.computeCanonicalContentHash(at: dst)
        #expect(countSrc == 4)
        #expect(countDst == 4)
        #expect(hashSrc == hashDst)

        let (_, zipFileCount) = ZipArchiveWriter.buildZipData(fromSources: [(dirPath: src, prefixDirName: nil)])
        #expect(zipFileCount == 4)
    }

    // MARK: - Bug #8: FSEventsWatcher allows ~/Projects and ignores /.claude/projects/

    @Test("FSEventsWatcher allows ~/Projects skills while still ignoring /.claude/projects/ and ancestor segments")
    func fsEventsWatcherAllowsProjectsFolder() {
        #expect(FSEventsWatcher.isMeaningfulEventPath("/Users/alice/Projects/my-app/.claude/skills/helper/SKILL.md"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/alice/.claude/projects/my-app/session.jsonl"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/alice/.claude/projects/my-app/SKILL.md"))
        #expect(!FSEventsWatcher.isMeaningfulEventPath("/Users/alice/Projects/my-app/.claude/skills/helper/.git/HEAD"))

        // Ignored directory names in ancestor segments above watched root must not suppress events inside watched root
        let watchedRoot = "/Users/alice/backups/my-skills"
        #expect(
            FSEventsWatcher.isMeaningfulEventPath(
                "/Users/alice/backups/my-skills/writer/SKILL.md",
                relativeTo: [watchedRoot]
            )
        )
        #expect(
            !FSEventsWatcher.isMeaningfulEventPath(
                "/Users/alice/backups/my-skills/writer/node_modules/pkg/index.js",
                relativeTo: [watchedRoot]
            )
        )
    }

    // MARK: - Bug #2 & #4: isProtectedNonOverwritePath & Triage symlink cycle / git protection

    @Test("isProtectedNonOverwritePath catches symlinks, /var vs /private/var, and standalone .git repos; Triage protects them")
    func protectedPathsAndSymlinkCycleSafety() throws {
        let (root, store) = try makeSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }

        // 1. Standalone git-tracked skill directory
        let standaloneRepo = "\(root)/my-standalone-skill"
        try fm.createDirectory(atPath: "\(standaloneRepo)/.git", withIntermediateDirectories: true)
        try "---\nname: standalone\n---\n# Standalone\n".write(toFile: "\(standaloneRepo)/SKILL.md", atomically: true, encoding: .utf8)
        #expect(VaultClient.isProtectedNonOverwritePath(standaloneRepo, home: root))

        // 2. Symlink in ~/.agents/skills pointing to a git-tracked repo skill
        let repoSkill = "\(root)/Projects/app/.claude/skills/tracked"
        try fm.createDirectory(atPath: "\(root)/Projects/app/.git", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: repoSkill, withIntermediateDirectories: true)
        try "---\nname: tracked\n---\n# Tracked\n".write(toFile: "\(repoSkill)/SKILL.md", atomically: true, encoding: .utf8)

        let agentsDir = "\(root)/.agents/skills"
        try fm.createDirectory(atPath: agentsDir, withIntermediateDirectories: true)
        let symlinkInVault = "\(agentsDir)/tracked"
        try fm.createSymbolicLink(atPath: symlinkInVault, withDestinationPath: repoSkill)
        #expect(VaultClient.isProtectedNonOverwritePath(symlinkInVault, home: root))

        // 3. /var vs /private/var mismatch when home uses /private/var and path uses /var (or vice versa)
        if root.hasPrefix("/private/var/") {
            let unprefixedHome = String(root.dropFirst("/private".count))
            let unprefixedRepoSkill = String(repoSkill.dropFirst("/private".count))
            #expect(VaultClient.isProtectedNonOverwritePath(unprefixedRepoSkill, home: root))
            #expect(VaultClient.isProtectedNonOverwritePath(repoSkill, home: unprefixedHome))
        }

        // 4. SkillTriage.linkToShared is a safe no-op when ~/.agents/skills/<slug> already symlinks to localPath
        let realTarget = "\(root)/.claude/skills/cycle-guard"
        try fm.createDirectory(atPath: realTarget, withIntermediateDirectories: true)
        try "---\nname: cycle-guard\n---\n# Keep me alive\n".write(toFile: "\(realTarget)/SKILL.md", atomically: true, encoding: .utf8)
        let vaultAlias = "\(agentsDir)/cycle-guard"
        try fm.createSymbolicLink(atPath: vaultAlias, withDestinationPath: realTarget)

        let triage = SkillTriage(store: store)
        let linkRes = triage.linkToShared(slug: "cycle-guard", localPath: realTarget, duplicatePaths: [repoSkill])
        #expect(linkRes.success)
        #expect(!ShelfStore.isSymbolicLink(atPath: realTarget))
        #expect(fm.fileExists(atPath: "\(realTarget)/SKILL.md"))
        #expect(!ShelfStore.isSymbolicLink(atPath: repoSkill))
        #expect(fm.fileExists(atPath: "\(repoSkill)/SKILL.md"))

        // 5. consolidationPlan excludes git-tracked project skill folder
        let plan = triage.consolidationPlan(slug: "tracked", sourcePath: realTarget, duplicatePaths: [repoSkill])
        #expect(!plan.linkPaths.contains(repoSkill))
    }

    // MARK: - Bug #21: Frontmatter metadata: {}, trailing spaces on ---, quote escaping

    @Test("Frontmatter handles trailing whitespace on --- fences, normalizes metadata: {}, and escapes quotes properly")
    func frontmatterEdgeCases() {
        // 1. Trailing horizontal whitespace on opening/closing fences + non-fence ---- inside YAML
        let rawWithSpaces = "---   \nname: demo\ndescription: |\n  ----\n  kept line\nmetadata: {}\n---  \t\n\n# Heading\nBody.\n"
        let parsed = FrontmatterParser.parse(rawWithSpaces)
        #expect(parsed.data["name"]?.stringValue == "demo")
        #expect(parsed.data["metadata"] == .object([:]))
        #expect(parsed.body.contains("# Heading"))

        // 2. upsertMetadataVersion normalizes inline `metadata: {}` before inserting version
        let upserted = FrontmatterParser.upsertMetadataVersion(in: rawWithSpaces, version: "1.2.3")
        #expect(!upserted.contains("metadata: {}"))
        #expect(upserted.contains("metadata:\n  version: \"1.2.3\""))
        let reparsed = FrontmatterParser.parse(upserted)
        #expect(FrontmatterParser.extractVersion(from: reparsed.data) == "1.2.3")
        #expect(reparsed.body.contains("# Heading"))

        // 3. stampFrontmatter normalizes `metadata: {}` and escapes quotes/backslashes
        let stamped = VaultNamespaceHelper.stampFrontmatter(
            rawWithSpaces,
            vaultId: "org/\"quoted\"\\slug",
            version: "v2",
            contentHash: "abc123"
        )
        #expect(!stamped.contains("metadata: {}"))
        #expect(stamped.components(separatedBy: "metadata:").count == 2) // exactly one metadata: block
        #expect(stamped.contains("vault_id: \"org/\\\"quoted\\\"\\\\slug\""))
        let reparsedStamped = FrontmatterParser.parse(stamped)
        if case .object(let meta) = reparsedStamped.data["metadata"] {
            #expect(meta["vault_id"]?.stringValue == "org/\"quoted\"\\slug")
            #expect(meta["version"]?.stringValue == "v2")
            #expect(meta["content_hash"]?.stringValue == "abc123")
        } else {
            Issue.record("Expected metadata object after stampFrontmatter")
        }
    }

    // MARK: - Bonus Regressions: Cursor project classification, .git preservation on restore, unique broken Issue IDs, loginStatus, truncated tree

    @Test("Catalog classifies project .cursor/skills as .project, restore preserves .git, and broken Issue IDs stay unique")
    func bonusCoreRegressions() throws {
        let (root, store) = try makeSandbox()
        let fm = FileManager.default
        defer { try? fm.removeItem(atPath: root) }

        // Bug #9: project <repo>/.cursor/skills classified as .project (not cursor-home)
        let projectCursorSkill = "\(root)/Projects/my-app/.cursor/skills/helper"
        let resolvedStore = HarnessCatalog.resolveStore(realPath: projectCursorSkill, home: root)
        #expect(resolvedStore.category == .project)
        #expect(resolvedStore.key != "cursor-home")

        let globalCursorSkill = "\(root)/.cursor/skills/helper"
        let globalStore = HarnessCatalog.resolveStore(realPath: globalCursorSkill, home: root)
        #expect(globalStore.key == "cursor-home")

        // Bug #11: VersionStore.restore preserves .git directory & readSkillMarkdown handles > 70 KB SKILL.md without deadlock
        let skillDir = "\(root)/.agents/skills/big-git-skill"
        try fm.createDirectory(atPath: "\(skillDir)/.git", withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(toFile: "\(skillDir)/.git/HEAD", atomically: true, encoding: .utf8)
        let largeBody = String(repeating: "Line of instructions for big skill.\n", count: 2500) // ~90 KB > 64 KB pipe buffer
        try "---\nname: big-git-skill\n---\n\(largeBody)".write(toFile: "\(skillDir)/SKILL.md", atomically: true, encoding: .utf8)

        let versionStore = SkillVersionStore(store: store)
        let v1 = try versionStore.publish(slug: "big-git-skill", skillDir: skillDir)
        let readBack = try versionStore.readSkillMarkdown(from: v1)
        #expect(readBack.utf8.count > 70_000)

        try "---\nname: big-git-skill\n---\nChanged\n".write(toFile: "\(skillDir)/SKILL.md", atomically: true, encoding: .utf8)
        _ = try versionStore.restore(slug: "big-git-skill", versionQuery: "v1", skillDir: skillDir)
        #expect(fm.fileExists(atPath: "\(skillDir)/.git/HEAD"))
        let restoredHead = try String(contentsOfFile: "\(skillDir)/.git/HEAD", encoding: .utf8)
        #expect(restoredHead == "ref: refs/heads/main\n")

        // Bug #24: Duplicate broken symlinks sharing a slug produce unique SkillIssue.id values
        let s1 = Skill(
            id: "id-aaa",
            name: "Broken Foo",
            slug: "foo",
            description: "",
            prompt: "",
            realPath: "\(root)/missing-1",
            store: SkillStore(key: "claude-home", label: "Claude", path: "~/.claude/skills", category: .app),
            updatedAt: "",
            fileCount: 0,
            sizeBytes: 0,
            apps: [SkillAppEntry(app: "claude", path: "~/.claude/skills/foo", kind: .broken, enabled: true)],
            invalid: true,
            error: "Broken symlink target"
        )
        let s2 = Skill(
            id: "id-bbb",
            name: "Broken Foo",
            slug: "foo",
            description: "",
            prompt: "",
            realPath: "\(root)/missing-2",
            store: SkillStore(key: "cursor-home", label: "Cursor", path: "~/.cursor/skills", category: .app),
            updatedAt: "",
            fileCount: 0,
            sizeBytes: 0,
            apps: [SkillAppEntry(app: "cursor", path: "~/.cursor/skills/foo", kind: .broken, enabled: true)],
            invalid: true,
            error: "Broken symlink target"
        )
        let scanResult = ScanResult(
            skills: [s1, s2],
            apps: [],
            stores: [],
            summary: ShelfSummary(totalSkills: 2, totalPlaces: 2, totalApps: 0, totalStores: 2, worthALookCount: 2),
            scannedAt: "",
            watchedFolders: []
        )
        let issues = SkillTriage(store: store).detectIssues(in: scanResult)
        let brokenIssues = issues.filter { $0.type == .broken }
        #expect(brokenIssues.count == 2)
        #expect(Set(brokenIssues.map(\.id)).count == 2)
    }

    @Test("VaultClient.loginStatus resets defaultNamespace on account switch and clears githubRepo when unlinked")
    func loginStatusResetsNamespaceAndRepo() async throws {
        let (root, store) = try makeSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        let tokenStore = InMemoryVaultTokenStore(initialToken: "sv_tok")
        let client = VaultClient(store: store, tokenStore: tokenStore, session: makePass3MockSession())
        try client.saveLocalState(
            VaultLocalState(
                baseUrl: "https://vault.test",
                accountHandle: "alice",
                defaultNamespace: "alice-org",
                repoLinked: true,
                githubRepo: "alice/old-repo"
            )
        )

        Pass3MockURLProtocol.handler = { req in
            let body: [String: Any] = [
                "user": ["id": "u2", "handle": "bob"],
                "githubConnected": false,
                "personalNamespace": [
                    "id": "ns2",
                    "slug": "bob",
                    "kind": "user",
                    "storageMode": "r2"
                ],
                "organizations": [],
                "token": ["id": "t2", "name": "cli", "prefix": "sv_", "scopes": ["*"]]
            ]
            let data = try JSONSerialization.data(withJSONObject: body)
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, data)
        }

        _ = try await client.loginStatus()
        let updated = client.loadLocalState()
        #expect(updated.accountHandle == "bob")
        #expect(updated.defaultNamespace == "bob")
        #expect(updated.repoLinked == false)
        #expect(updated.githubRepo == nil)
    }

    @Test("SkillsShClient.fetchRepoTree surfaces an error when GitHub reports truncated tree")
    func fetchRepoTreeRejectsTruncated() async throws {
        let (root, store) = try makeSandbox()
        defer { try? FileManager.default.removeItem(atPath: root) }

        Pass3MockURLProtocol.handler = { req in
            let json = #"{"sha":"rootsha","truncated":true,"tree":[]}"#
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data(json.utf8))
        }

        let client = SkillsShClient(store: store, session: makePass3MockSession())
        await #expect(throws: SkillsShError.self) {
            _ = try await client.fetchRepoTree(repo: "acme/huge-monorepo")
        }
    }
}
