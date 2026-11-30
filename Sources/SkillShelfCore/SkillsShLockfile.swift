import Darwin
import Foundation

public struct SkillsShLockEntry: Codable, Sendable, Hashable {
    public var source: String
    public var sourceType: String?
    public var sourceUrl: String?
    public var skillPath: String?
    public var skillFolderHash: String?
    public var installedAt: String?
    public var updatedAt: String?

    public init(
        source: String,
        sourceType: String? = "github",
        sourceUrl: String? = nil,
        skillPath: String? = nil,
        skillFolderHash: String? = nil,
        installedAt: String? = nil,
        updatedAt: String? = nil
    ) {
        self.source = source
        self.sourceType = sourceType
        self.sourceUrl = sourceUrl
        self.skillPath = skillPath
        self.skillFolderHash = skillFolderHash
        self.installedAt = installedAt
        self.updatedAt = updatedAt
    }

    /// Directory path inside the GitHub repo (e.g. "skills/animation-vocabulary" from "skills/animation-vocabulary/SKILL.md").
    public var skillFolderPath: String {
        guard let skillPath, !skillPath.isEmpty else { return "" }
        let normalized = skillPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalized.hasSuffix("/SKILL.md") {
            return String(normalized.dropLast("/SKILL.md".count))
        }
        if normalized == "SKILL.md" {
            return ""
        }
        return normalized
    }

    public var githubRepoSlug: String? {
        if source.contains("/"), !source.contains("://") {
            return source
        }
        if let url = sourceUrl {
            let cleaned = url
                .replacingOccurrences(of: "https://github.com/", with: "")
                .replacingOccurrences(of: "http://github.com/", with: "")
                .replacingOccurrences(of: ".git", with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if cleaned.split(separator: "/").count == 2 {
                return cleaned
            }
        }
        return nil
    }
}

public struct SkillsShLockFile: Codable, Sendable, Hashable {
    public var version: Int
    public var skills: [String: SkillsShLockEntry]

    public init(version: Int = 3, skills: [String: SkillsShLockEntry] = [:]) {
        self.version = version
        self.skills = skills
    }
}

public struct UpstreamCommitEntry: Codable, Sendable, Hashable, Identifiable {
    public var id: String { sha }
    public var sha: String
    public var shortSha: String
    public var message: String
    public var author: String
    public var date: String
    public var htmlUrl: String?

    public init(
        sha: String,
        message: String,
        author: String,
        date: String,
        htmlUrl: String? = nil
    ) {
        self.sha = sha
        self.shortSha = String(sha.prefix(7))
        self.message = message
        self.author = author
        self.date = date
        self.htmlUrl = htmlUrl
    }
}

public struct SkillsShUpdateCheckResult: Codable, Sendable, Hashable {
    public var slug: String
    public var source: String
    public var installedHash: String?
    public var upstreamHash: String?
    public var updateAvailable: Bool
    public var checkedAt: String

    public init(
        slug: String,
        source: String,
        installedHash: String?,
        upstreamHash: String?,
        updateAvailable: Bool,
        checkedAt: String
    ) {
        self.slug = slug
        self.source = source
        self.installedHash = installedHash
        self.upstreamHash = upstreamHash
        self.updateAvailable = updateAvailable
        self.checkedAt = checkedAt
    }
}

public struct SkillsShUpdateCheckReport: Sendable {
    public let results: [SkillsShUpdateCheckResult]
    public let failedSkillCount: Int
    public let persistenceError: String?
}

public enum SkillsShError: LocalizedError, Sendable {
    case notManagedBySkillsSh(String)
    case invalidRepositorySource(String)
    case networkFailed(String)
    case updateFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notManagedBySkillsSh(let slug):
            return "'\(slug)' is not managed by skills.sh."
        case .invalidRepositorySource(let source):
            return "Could not resolve GitHub repository from '\(source)'."
        case .networkFailed(let detail):
            return "GitHub lookup failed: \(detail)"
        case .updateFailed(let detail):
            return "skills.sh update failed: \(detail)"
        }
    }
}

public struct SkillsShClient: Sendable {
    public let store: ShelfStore
    private let session: URLSession

    public init(store: ShelfStore = ShelfStore()) {
        self.init(store: store, session: .shared)
    }

    init(store: ShelfStore, session: URLSession) {
        self.store = store
        self.session = session
    }

    public var globalLockfilePath: String {
        (store.userHome as NSString).appendingPathComponent(".agents/.skill-lock.json")
    }

    public func loadLockfile() -> SkillsShLockFile {
        let fm = FileManager.default
        guard fm.fileExists(atPath: globalLockfilePath),
              let data = try? Data(contentsOf: URL(fileURLWithPath: globalLockfilePath)),
              let decoded = try? JSONDecoder().decode(SkillsShLockFile.self, from: data)
        else {
            return SkillsShLockFile()
        }
        return decoded
    }

    public func lockEntry(for slug: String) -> SkillsShLockEntry? {
        let lock = loadLockfile()
        if let exact = lock.skills[slug] {
            return exact
        }
        let lower = slug.lowercased()
        return lock.skills.first { $0.key.lowercased() == lower }?.value
    }

    public func checkForUpdates(slugs: [String]? = nil) async -> [SkillsShUpdateCheckResult] {
        await checkForUpdatesReport(slugs: slugs).results
    }

    /// Checks a limited number of repositories at once and reports how many skills could not be compared.
    public func checkForUpdatesReport(slugs: [String]? = nil) async -> SkillsShUpdateCheckReport {
        let lock = loadLockfile()
        let filterSet = slugs.map { Set($0.map { $0.lowercased() }) }
        let targets = lock.skills.filter { slug, _ in filterSet?.contains(slug.lowercased()) ?? true }
        let byRepo = Dictionary(grouping: targets.compactMap { slug, entry in
            entry.githubRepoSlug.map { (repo: $0, slug: slug, entry: entry) }
        }, by: \.repo)
        let checkedAt = PathUtils.isoTimestamp()
        let compare: @Sendable (String) async -> [SkillsShUpdateCheckResult] = { repo in
            guard let tree = try? await fetchRepoTreeHashes(repo: repo), let skills = byRepo[repo] else {
                return []
            }
            return skills.compactMap { skill in
                let folder = skill.entry.skillFolderPath
                guard let upstreamHash = tree[folder.isEmpty ? "__ROOT__" : folder],
                      let installedHash = skill.entry.skillFolderHash else { return nil }
                return SkillsShUpdateCheckResult(
                    slug: skill.slug,
                    source: skill.entry.source,
                    installedHash: installedHash,
                    upstreamHash: upstreamHash,
                    updateAvailable: upstreamHash != installedHash,
                    checkedAt: checkedAt
                )
            }
        }

        let checked = await withTaskGroup(of: [SkillsShUpdateCheckResult].self) { group in
            var pending = byRepo.keys.makeIterator()
            for _ in 0..<4 {
                guard let repo = pending.next() else { break }
                group.addTask { await compare(repo) }
            }

            var checked: [SkillsShUpdateCheckResult] = []
            for await results in group {
                checked.append(contentsOf: results)
                if let next = pending.next(), !Task.isCancelled {
                    group.addTask { await compare(next) }
                }
            }
            return checked
        }

        let currentLock = loadLockfile()
        let results = checked
            .filter { currentLock.skills[$0.slug] == targets[$0.slug] }
            .sorted { $0.slug.localizedCaseInsensitiveCompare($1.slug) == .orderedAscending }

        var persistenceError: String?
        if !results.isEmpty, !Task.isCancelled {
            let versionStore = SkillVersionStore(store: store)
            var index = versionStore.loadIndex()
            for result in results {
                guard let entry = currentLock.skills[result.slug] else { continue }
                let key = result.slug.lowercased()
                var history = index.skills[key] ?? SkillVersionHistory(slug: result.slug)
                history.provenance.kind = .skillsSh
                history.provenance.sourceRef = entry.source
                history.provenance.skillPath = entry.skillPath
                history.provenance.installedHash = result.installedHash
                history.provenance.upstreamUpdatedAt = entry.updatedAt ?? entry.installedAt
                history.provenance.upstreamVersion = result.upstreamHash.map { String($0.prefix(7)) }
                history.provenance.upstreamHash = result.upstreamHash
                history.provenance.checkedAt = result.checkedAt
                index.skills[key] = history
            }
            do {
                try versionStore.saveIndex(index)
            } catch {
                persistenceError = error.localizedDescription
            }
        }
        return SkillsShUpdateCheckReport(
            results: results, failedSkillCount: targets.count - results.count, persistenceError: persistenceError
        )
    }

    /// Fetches recent upstream commits touching this skill's folder on GitHub.
    public func fetchUpstreamHistory(for slug: String, limit: Int = 8) async throws -> [UpstreamCommitEntry] {
        guard let entry = lockEntry(for: slug) else {
            throw SkillsShError.notManagedBySkillsSh(slug)
        }
        guard let repo = entry.githubRepoSlug else {
            throw SkillsShError.invalidRepositorySource(entry.source)
        }
        let folder = entry.skillFolderPath
        var components = URLComponents(string: "https://api.github.com/repos/\(repo)/commits")!
        var queryItems = [URLQueryItem(name: "per_page", value: "\(max(1, min(limit, 20)))")]
        if !folder.isEmpty {
            queryItems.append(URLQueryItem(name: "path", value: folder))
        }
        components.queryItems = queryItems

        let data = try await githubGet(url: components.url!)
        struct RawCommit: Decodable {
            struct CommitBody: Decodable {
                struct Author: Decodable {
                    var name: String?
                    var date: String?
                }
                var message: String
                var author: Author?
            }
            var sha: String
            var html_url: String?
            var commit: CommitBody
        }
        let decoded = try JSONDecoder().decode([RawCommit].self, from: data)
        return decoded.map { raw in
            let firstLine = raw.commit.message
                .components(separatedBy: .newlines)
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Update"
            return UpstreamCommitEntry(
                sha: raw.sha,
                message: firstLine,
                author: raw.commit.author?.name ?? repo.split(separator: "/").first.map(String.init) ?? "Upstream",
                date: raw.commit.author?.date ?? "",
                htmlUrl: raw.html_url
            )
        }
    }

    /// Fetches the latest upstream `SKILL.md` from GitHub and computes a diff against the local working copy.
    public func fetchUpstreamDiff(for slug: String, skillDir: String) async throws -> SkillDiffResult {
        guard let entry = lockEntry(for: slug) else {
            throw SkillsShError.notManagedBySkillsSh(slug)
        }
        guard let repo = entry.githubRepoSlug else {
            throw SkillsShError.invalidRepositorySource(entry.source)
        }
        let remotePath = entry.skillPath?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? "SKILL.md"
        guard let rawUrl = URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(remotePath)") else {
            throw SkillsShError.invalidRepositorySource(repo)
        }
        let data = try await githubGet(url: rawUrl, acceptRaw: true)
        guard let remoteText = String(data: data, encoding: .utf8) else {
            throw SkillsShError.networkFailed("Could not decode upstream SKILL.md as UTF-8.")
        }

        let tempDir = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-upstream-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(atPath: tempDir) }
        try FileManager.default.createDirectory(atPath: tempDir, withIntermediateDirectories: true)
        let remoteFile = (tempDir as NSString).appendingPathComponent("SKILL.md")
        try remoteText.write(toFile: remoteFile, atomically: true, encoding: .utf8)

        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localFile = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        let triage = SkillTriage(store: store)
        var result = triage.computeDiff(fileA: localFile, fileB: remoteFile)
        result.fileA = "\(slug) (Installed)"
        result.fileB = "\(slug) (Latest on \(entry.source))"
        return result
    }

    /// Safely updates a `skills.sh`-managed skill to the latest upstream version without creating
    /// a fake local `v1`/`v2` (saves a silent backup under `~/.skillemetry/shelf/backups/<slug>/`).
    @discardableResult
    public func updateSkill(slug: String, skillDir: String) async throws -> SkillVersionSummary {
        try await syncFromUpstream(slug: slug, skillDir: skillDir, backupPrefix: "pre-update", resetFork: false)
    }

    /// Reverts local edits (or un-forks a forked skill) back to the clean `skills.sh` upstream copy,
    /// saving a silent backup of local changes first.
    @discardableResult
    public func revertToUpstream(slug: String, skillDir: String) async throws -> SkillVersionSummary {
        try await syncFromUpstream(slug: slug, skillDir: skillDir, backupPrefix: "pre-revert", resetFork: true)
    }

    private func syncFromUpstream(
        slug: String,
        skillDir: String,
        backupPrefix: String,
        resetFork: Bool
    ) async throws -> SkillVersionSummary {
        guard let entry = lockEntry(for: slug) else {
            throw SkillsShError.notManagedBySkillsSh(slug)
        }
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let fm = FileManager.default
        let versionStore = SkillVersionStore(store: store)

        // Always keep an invisible safety backup before overwriting on disk
        if fm.fileExists(atPath: resolvedDir) {
            let stamp = PathUtils.isoTimestamp()
                .replacingOccurrences(of: ":", with: "-")
                .replacingOccurrences(of: ".", with: "-")
            let backupPath = (store.backupsDir(for: slug) as NSString)
                .appendingPathComponent("\(backupPrefix)-\(stamp)")
            try fm.createDirectory(atPath: store.backupsDir(for: slug), withIntermediateDirectories: true)
            try ShelfStore.copyDirectoryDereferencingSymlinks(from: resolvedDir, to: backupPath)
        }

        let preHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
        var updatedViaNpx = false

        if !resetFork, let npxPath = findNpxExecutable() {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: npxPath)
            proc.arguments = ["-y", "skills", "update", slug]
            var env = ProcessInfo.processInfo.environment
            let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
            env["PATH"] = env["PATH"].map { "\($0):\(extraPath)" } ?? extraPath
            proc.environment = env
            proc.standardError = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            if (try? proc.run()) != nil {
                updatedViaNpx = await waitForUpdateProcess(proc, timeout: .seconds(45))
                try Task.checkCancellation()
            }
        }

        let postNpxHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
        var resolvedUpstreamSha: String?
        if resetFork || !updatedViaNpx || postNpxHash == preHash {
            guard let repo = entry.githubRepoSlug else {
                throw SkillsShError.invalidRepositorySource(entry.source)
            }
            let snapshot = try await fetchRepoTree(repo: repo)
            let folder = entry.skillFolderPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let prefix = folder.isEmpty ? "" : "\(folder)/"
            let remoteFiles: [(repoPath: String, relativePath: String)] = snapshot.blobPaths.compactMap { path in
                if prefix.isEmpty {
                    return (path, path)
                }
                guard path.hasPrefix(prefix) else { return nil }
                let rel = String(path.dropFirst(prefix.count))
                return rel.isEmpty ? nil : (path, rel)
            }
            guard remoteFiles.contains(where: { $0.relativePath == "SKILL.md" }) else {
                throw SkillsShError.networkFailed("Upstream skill directory is missing SKILL.md.")
            }

            let tempStage = (NSTemporaryDirectory() as NSString)
                .appendingPathComponent("skillshelf-upstream-\(UUID().uuidString)")
            defer { try? fm.removeItem(atPath: tempStage) }
            try fm.createDirectory(atPath: tempStage, withIntermediateDirectories: true)

            for file in remoteFiles {
                let components = file.relativePath.split(separator: "/")
                guard !file.relativePath.hasPrefix("/"),
                      !components.contains(".."),
                      !components.contains(".")
                else { continue }
                guard let encodedPath = file.repoPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                      let rawUrl = URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(encodedPath)")
                else {
                    throw SkillsShError.invalidRepositorySource(repo)
                }
                let data = try await githubGet(url: rawUrl, acceptRaw: true)
                let stagedPath = (tempStage as NSString).appendingPathComponent(file.relativePath)
                let parentDir = (stagedPath as NSString).deletingLastPathComponent
                try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
                try ZipArchiveWriter.writeDataAtomically(data, to: stagedPath)
            }

            // Replace directory contents in place so symlinks pointing to `resolvedDir` remain valid.
            try fm.createDirectory(atPath: resolvedDir, withIntermediateDirectories: true)
            let existingItems = try fm.contentsOfDirectory(atPath: resolvedDir)
            for item in existingItems {
                let itemPath = (resolvedDir as NSString).appendingPathComponent(item)
                try fm.removeItem(atPath: itemPath)
            }
            let stagedItems = try fm.contentsOfDirectory(atPath: tempStage)
            for item in stagedItems {
                let src = (tempStage as NSString).appendingPathComponent(item)
                let dst = (resolvedDir as NSString).appendingPathComponent(item)
                try fm.copyItem(atPath: src, toPath: dst)
            }

            if let newSha = folder.isEmpty ? snapshot.treeHashes["__ROOT__"] : snapshot.treeHashes[folder] {
                resolvedUpstreamSha = newSha
                updateLockfileHash(slug: slug, newHash: newSha)
            }
        }

        let newContentHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
        let refreshedLock = lockEntry(for: slug) ?? entry
        let now = PathUtils.isoTimestamp()

        let key = slug.lowercased()
        var index = versionStore.loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        history.provenance.kind = .skillsSh
        history.provenance.sourceRef = refreshedLock.source
        history.provenance.skillPath = refreshedLock.skillPath
        history.provenance.installedHash = resolvedUpstreamSha ?? refreshedLock.skillFolderHash
        history.provenance.installedContentHash = newContentHash
        history.provenance.upstreamUpdatedAt = refreshedLock.updatedAt ?? now
        history.provenance.upstreamHash = resolvedUpstreamSha ?? refreshedLock.skillFolderHash
        history.provenance.checkedAt = now
        history.provenance.isForked = false
        history.currentVersion = nil
        history.versions = []
        index.skills[key] = history
        try versionStore.saveIndex(index)

        return versionStore.status(for: slug, skillDir: resolvedDir)
    }

    // MARK: - Helpers

    private struct RepoTreeSnapshot {
        var treeHashes: [String: String]
        var blobPaths: [String]
    }

    private func fetchRepoTreeHashes(repo: String) async throws -> [String: String] {
        try await fetchRepoTree(repo: repo).treeHashes
    }

    private func fetchRepoTree(repo: String) async throws -> RepoTreeSnapshot {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/git/trees/HEAD?recursive=1") else {
            throw SkillsShError.invalidRepositorySource(repo)
        }
        let data = try await githubGet(url: url)
        struct TreeResponse: Decodable {
            struct TreeItem: Decodable {
                var path: String
                var type: String
                var sha: String
            }
            var sha: String
            var tree: [TreeItem]
        }
        let decoded = try JSONDecoder().decode(TreeResponse.self, from: data)
        var map: [String: String] = ["__ROOT__": decoded.sha]
        var blobs: [String] = []
        for item in decoded.tree {
            if item.type == "tree" {
                map[item.path] = item.sha
            } else if item.type == "blob" {
                blobs.append(item.path)
            }
        }
        return RepoTreeSnapshot(treeHashes: map, blobPaths: blobs)
    }

    private func githubGet(url: URL, acceptRaw: Bool = false) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("SkillShelf/1.0", forHTTPHeaderField: "User-Agent")
        if !acceptRaw {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        if let token = ProcessInfo.processInfo.environment["GITHUB_TOKEN"], !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SkillsShError.networkFailed("Invalid HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SkillsShError.networkFailed("HTTP \(http.statusCode) from \(url.host ?? "GitHub").")
        }
        return data
    }

    private func waitForUpdateProcess(_ process: Process, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        let pid = process.processIdentifier
        // Foundation normally creates a separate process group. Stop npm's children as well.
        let processGroup = getpgid(pid) == pid ? -pid : pid
        while process.isRunning {
            if Task.isCancelled || ContinuousClock.now >= deadline {
                _ = kill(processGroup, SIGKILL)
                process.waitUntilExit()
                return false
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return process.terminationReason == .exit && process.terminationStatus == 0
    }

    private func findNpxExecutable() -> String? {
        let candidates = [
            "/opt/homebrew/bin/npx",
            "/usr/local/bin/npx",
            "/usr/bin/npx"
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func updateLockfileHash(slug: String, newHash: String) {
        let lockUrl = URL(fileURLWithPath: globalLockfilePath)
        guard let existingData = try? Data(contentsOf: lockUrl),
              var root = (try? JSONSerialization.jsonObject(with: existingData)) as? [String: Any],
              var skills = root["skills"] as? [String: Any]
        else { return }

        let key = skills.keys.first { $0.lowercased() == slug.lowercased() } ?? slug
        guard var entry = skills[key] as? [String: Any] else { return }
        entry["skillFolderHash"] = newHash
        entry["updatedAt"] = PathUtils.isoTimestamp()
        skills[key] = entry
        root["skills"] = skills

        if let data = try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) {
            try? ZipArchiveWriter.writeDataAtomically(data, to: globalLockfilePath)
        }
    }
}
