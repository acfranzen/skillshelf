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

public struct SkillsShCatalogSkill: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var source: String
    public var skillId: String
    public var name: String
    public var installs: Int

    public init(
        id: String,
        source: String,
        skillId: String,
        name: String,
        installs: Int
    ) {
        self.id = id
        self.source = source
        self.skillId = skillId
        self.name = name
        self.installs = installs
    }

    public var githubRepoSlug: String? {
        let trimmed = source.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.contains("://") else { return nil }
        let parts = trimmed.split(separator: "/")
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return trimmed
    }

    /// Hostname for RFC/.well-known hosted skills (e.g. `uizze.sh`, `open.feishu.cn`).
    public var wellKnownDomain: String? {
        guard githubRepoSlug == nil else { return nil }
        let trimmed = source
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, !trimmed.contains("/"), trimmed.contains(".") else { return nil }
        return trimmed
    }

    public var canonicalUrl: URL? {
        if githubRepoSlug != nil {
            return URL(string: "https://skills.sh/\(id)")
        }
        return URL(string: "https://skills.sh/site/\(id)")
    }

    public var githubRepoUrl: URL? {
        githubRepoSlug.flatMap { URL(string: "https://github.com/\($0)") }
    }

    public var sourceHomeUrl: URL? {
        if let githubRepoUrl { return githubRepoUrl }
        return wellKnownDomain.flatMap { URL(string: "https://\($0)") }
    }

    public var formattedInstalls: String {
        if installs >= 1_000_000 {
            let value = Double(installs) / 1_000_000.0
            return String(format: "%.1fM", value)
        }
        if installs >= 1_000 {
            let value = Double(installs) / 1_000.0
            return value >= 100 ? String(format: "%.0fK", value) : String(format: "%.1fK", value)
        }
        return "\(installs)"
    }
}

public struct SkillsShSearchResponse: Sendable, Equatable {
    public var query: String
    public var skills: [SkillsShCatalogSkill]
    public var durationMs: Int?

    public init(query: String, skills: [SkillsShCatalogSkill], durationMs: Int? = nil) {
        self.query = query
        self.skills = skills
        self.durationMs = durationMs
    }
}

public struct SkillsShSkillPreview: Sendable, Equatable {
    public var skill: SkillsShCatalogSkill
    public var skillPath: String
    public var folderPath: String
    public var folderHash: String?
    public var declaredName: String?
    public var description: String?
    public var declaredVersion: String?
    public var author: String?
    public var license: String?
    public var markdownBody: String
    public var rawSkillMarkdown: String
    public var lineCount: Int
    public var files: [String]

    public init(
        skill: SkillsShCatalogSkill,
        skillPath: String,
        folderPath: String,
        folderHash: String?,
        declaredName: String?,
        description: String?,
        declaredVersion: String?,
        author: String? = nil,
        license: String? = nil,
        markdownBody: String,
        rawSkillMarkdown: String,
        lineCount: Int,
        files: [String]
    ) {
        self.skill = skill
        self.skillPath = skillPath
        self.folderPath = folderPath
        self.folderHash = folderHash
        self.declaredName = declaredName
        self.description = description
        self.declaredVersion = declaredVersion
        self.author = author
        self.license = license
        self.markdownBody = markdownBody
        self.rawSkillMarkdown = rawSkillMarkdown
        self.lineCount = lineCount
        self.files = files
    }
}

public struct SkillsShInstallResult: Sendable {
    public var slug: String
    public var installedPath: String
    public var linkedHarnesses: [String]
    public var usedNpxFallback: Bool
    public var versionSummary: SkillVersionSummary

    public init(
        slug: String,
        installedPath: String,
        linkedHarnesses: [String],
        usedNpxFallback: Bool,
        versionSummary: SkillVersionSummary
    ) {
        self.slug = slug
        self.installedPath = installedPath
        self.linkedHarnesses = linkedHarnesses
        self.usedNpxFallback = usedNpxFallback
        self.versionSummary = versionSummary
    }
}

public enum SkillsShError: LocalizedError, Sendable {
    case notManagedBySkillsSh(String)
    case invalidRepositorySource(String)
    case invalidSkillSlug(String)
    case previewUnavailable(String)
    case rateLimited(String)
    case networkFailed(String)
    case updateFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notManagedBySkillsSh(let slug):
            return "'\(slug)' is not managed by skills.sh."
        case .invalidRepositorySource(let source):
            return "Could not resolve GitHub repository from '\(source)'."
        case .invalidSkillSlug(let slug):
            return "Invalid skill identifier '\(slug)'."
        case .previewUnavailable(let detail):
            return "Preview unavailable: \(detail)"
        case .rateLimited(let host):
            return "Rate limited by \(host). Try again shortly."
        case .networkFailed(let detail):
            return "Network lookup failed: \(detail)"
        case .updateFailed(let detail):
            return "skills.sh operation failed: \(detail)"
        }
    }
}

public struct SkillsShClient: Sendable {
    public let store: ShelfStore
    private let session: URLSession
    private let githubTokenOverride: String?

    private static let allowedGitHubAuthHosts: Set<String> = [
        "api.github.com",
        "raw.githubusercontent.com"
    ]

    private final class CachedGhTokenBox: @unchecked Sendable {
        static let shared = CachedGhTokenBox()
        private let lock = NSLock()
        private var resolved = false
        private var token: String?

        func get() -> String? {
            lock.lock()
            if resolved {
                let value = token
                lock.unlock()
                return value
            }
            lock.unlock()

            let fetched = Self.readGhCliToken()
            lock.lock()
            if !resolved {
                token = fetched
                resolved = true
            }
            let value = token
            lock.unlock()
            return value
        }

        private static func readGhCliToken() -> String? {
            guard NSClassFromString("XCTestCase") == nil else { return nil }
            let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
            guard let ghPath = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                return nil
            }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: ghPath)
            proc.arguments = ["auth", "token"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            guard (try? proc.run()) != nil else { return nil }
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            let trimmed = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed?.isEmpty == false) ? trimmed : nil
        }
    }

    public init(store: ShelfStore = ShelfStore()) {
        self.init(store: store, session: .shared, githubTokenOverride: nil)
    }

    init(store: ShelfStore, session: URLSession, githubTokenOverride: String? = nil) {
        self.store = store
        self.session = session
        self.githubTokenOverride = githubTokenOverride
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

    private struct UpstreamTarget: Sendable {
        var kind: SkillProvenanceKind
        var slug: String
        var source: String
        var repo: String
        var skillPath: String?
        var installedHash: String?
        var updatedAt: String?
        var lockEntry: SkillsShLockEntry?

        var skillFolderPath: String {
            guard let skillPath else { return "" }
            let trimmed = skillPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmed == "SKILL.md" || trimmed.isEmpty { return "" }
            let dir = (trimmed as NSString).deletingLastPathComponent
            return dir == "." ? "" : dir
        }
    }

    public static func normalizeGitHubRepoSlug(_ raw: String) -> String? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("git@github.com:") {
            trimmed = String(trimmed.dropFirst("git@github.com:".count))
        } else if trimmed.hasPrefix("ssh://git@github.com/") {
            trimmed = String(trimmed.dropFirst("ssh://git@github.com/".count))
        } else if trimmed.hasPrefix("https://github.com/") {
            trimmed = String(trimmed.dropFirst("https://github.com/".count))
        } else if trimmed.hasPrefix("http://github.com/") {
            trimmed = String(trimmed.dropFirst("http://github.com/".count))
        } else if trimmed.hasPrefix("github.com/") {
            trimmed = String(trimmed.dropFirst("github.com/".count))
        } else if trimmed.contains("://") {
            return nil
        }

        trimmed = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let parts = trimmed.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard !owner.isEmpty, !repo.isEmpty,
              owner.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }),
              repo.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." })
        else { return nil }
        return "\(owner)/\(repo)"
    }

    /// Extracts `(owner/repo, optionalSubpath)` from a GitHub repo string or `/tree/<branch>/<subpath>` URL.
    public static func parseGitHubInput(_ raw: String) -> (repo: String, subpath: String?)? {
        guard let repo = normalizeGitHubRepoSlug(raw) else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = trimmed.range(of: "github.com/") {
            let afterHost = String(trimmed[range.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = afterHost.split(separator: "/").map(String.init)
            // owner / repo / (tree|blob) / branch / subpath...
            if parts.count >= 5 && (parts[2] == "tree" || parts[2] == "blob") {
                let subpath = parts.dropFirst(4).joined(separator: "/")
                return (repo, subpath.isEmpty ? nil : subpath)
            }
        }
        return (repo, nil)
    }

    private func resolveUpstreamTarget(for slug: String) -> UpstreamTarget? {
        if let entry = lockEntry(for: slug), let repo = entry.githubRepoSlug {
            return UpstreamTarget(
                kind: .skillsSh,
                slug: slug,
                source: entry.source,
                repo: repo,
                skillPath: entry.skillPath,
                installedHash: entry.skillFolderHash,
                updatedAt: entry.updatedAt ?? entry.installedAt,
                lockEntry: entry
            )
        }
        let versionStore = SkillVersionStore(store: store)
        let index = versionStore.loadIndex()
        if let history = index.skills[slug.lowercased()],
           history.provenance.kind == .github,
           let sourceRef = history.provenance.sourceRef,
           let repo = Self.normalizeGitHubRepoSlug(sourceRef) {
            return UpstreamTarget(
                kind: .github,
                slug: history.slug,
                source: repo,
                repo: repo,
                skillPath: history.provenance.skillPath,
                installedHash: history.provenance.installedHash,
                updatedAt: history.provenance.upstreamUpdatedAt,
                lockEntry: nil
            )
        }
        return nil
    }

    public func checkForUpdates(slugs: [String]? = nil) async -> [SkillsShUpdateCheckResult] {
        await checkForUpdatesReport(slugs: slugs).results
    }

    /// Checks a limited number of repositories at once (covering both `skills.sh` and GitHub-linked skills)
    /// and reports how many skills could not be compared.
    public func checkForUpdatesReport(slugs: [String]? = nil) async -> SkillsShUpdateCheckReport {
        let lock = loadLockfile()
        let versionStore = SkillVersionStore(store: store)
        let initialIndex = versionStore.loadIndex()
        let filterSet = slugs.map { Set($0.map { $0.lowercased() }) }

        var targetsByLower: [String: UpstreamTarget] = [:]
        var skippedInvalidTargets = 0
        for (slug, entry) in lock.skills {
            let lower = slug.lowercased()
            guard filterSet?.contains(lower) ?? true else { continue }
            guard let repo = entry.githubRepoSlug else {
                skippedInvalidTargets += 1
                continue
            }
            targetsByLower[lower] = UpstreamTarget(
                kind: .skillsSh,
                slug: slug,
                source: entry.source,
                repo: repo,
                skillPath: entry.skillPath,
                installedHash: entry.skillFolderHash,
                updatedAt: entry.updatedAt ?? entry.installedAt,
                lockEntry: entry
            )
        }

        for (lower, history) in initialIndex.skills {
            guard filterSet?.contains(lower) ?? true else { continue }
            guard targetsByLower[lower] == nil else { continue }
            guard history.provenance.kind == .github,
                  history.provenance.isForked != true,
                  let sourceRef = history.provenance.sourceRef,
                  let repo = Self.normalizeGitHubRepoSlug(sourceRef)
            else { continue }
            targetsByLower[lower] = UpstreamTarget(
                kind: .github,
                slug: history.slug,
                source: repo,
                repo: repo,
                skillPath: history.provenance.skillPath,
                installedHash: history.provenance.installedHash,
                updatedAt: history.provenance.upstreamUpdatedAt,
                lockEntry: nil
            )
        }

        let byRepo = Dictionary(grouping: Array(targetsByLower.values), by: \.repo)
        let checkedAt = PathUtils.isoTimestamp()
        let compare: @Sendable (String) async -> [SkillsShUpdateCheckResult] = { repo in
            guard let tree = try? await fetchRepoTreeHashes(repo: repo), let skills = byRepo[repo] else {
                return []
            }
            return skills.compactMap { skill in
                let folder = skill.skillFolderPath
                guard let upstreamHash = tree[folder.isEmpty ? "__ROOT__" : folder],
                      let installedHash = skill.installedHash else { return nil }
                return SkillsShUpdateCheckResult(
                    slug: skill.slug,
                    source: skill.source,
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
        let currentIndex = versionStore.loadIndex()
        let results = checked
            .filter { result in
                let lower = result.slug.lowercased()
                guard let target = targetsByLower[lower] else { return false }
                switch target.kind {
                case .skillsSh:
                    return currentLock.skills[result.slug] == target.lockEntry
                case .github:
                    return currentIndex.skills[lower]?.provenance.kind == .github
                        && currentIndex.skills[lower]?.provenance.sourceRef == target.source
                default:
                    return false
                }
            }
            .sorted { $0.slug.localizedCaseInsensitiveCompare($1.slug) == .orderedAscending }

        var persistenceError: String?
        if !results.isEmpty, !Task.isCancelled {
            var index = currentIndex
            for result in results {
                let key = result.slug.lowercased()
                guard let target = targetsByLower[key] else { continue }
                var history = index.skills[key] ?? SkillVersionHistory(slug: result.slug)
                if target.kind == .skillsSh, let entry = currentLock.skills[result.slug] {
                    history.provenance.kind = .skillsSh
                    history.provenance.sourceRef = entry.source
                    history.provenance.skillPath = entry.skillPath
                    history.provenance.installedHash = result.installedHash
                    history.provenance.upstreamUpdatedAt = entry.updatedAt ?? entry.installedAt
                } else if target.kind == .github {
                    history.provenance.kind = .github
                    history.provenance.sourceRef = target.source
                    history.provenance.skillPath = target.skillPath
                    history.provenance.installedHash = result.installedHash
                }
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
            results: results,
            failedSkillCount: (targetsByLower.count + skippedInvalidTargets) - results.count,
            persistenceError: persistenceError
        )
    }

    /// Fetches recent upstream commits touching this skill's folder on GitHub.
    public func fetchUpstreamHistory(for slug: String, limit: Int = 8) async throws -> [UpstreamCommitEntry] {
        guard let target = resolveUpstreamTarget(for: slug) else {
            throw SkillsShError.notManagedBySkillsSh(slug)
        }
        let repo = target.repo
        let folder = target.skillFolderPath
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
        guard let target = resolveUpstreamTarget(for: slug) else {
            throw SkillsShError.notManagedBySkillsSh(slug)
        }
        let repo = target.repo
        let remotePath = target.skillPath?.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? "SKILL.md"
        guard let encodedPath = remotePath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let rawUrl = URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(encodedPath)")
        else {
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
        result.fileB = "\(slug) (Latest on \(target.source))"
        return result
    }

    /// Safely updates an upstream-managed (`skills.sh` or `GitHub`) skill to the latest upstream version without creating
    /// a fake local `v1`/`v2` (saves a silent backup under `~/.skillemetry/shelf/backups/<slug>/`).
    @discardableResult
    public func updateSkill(slug: String, skillDir: String) async throws -> SkillVersionSummary {
        try await syncFromUpstream(slug: slug, skillDir: skillDir, backupPrefix: "pre-update", resetFork: false)
    }

    /// Reverts local edits (or un-forks a forked skill) back to the clean upstream copy,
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
        guard let target = resolveUpstreamTarget(for: slug) else {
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

        if target.kind == .skillsSh, !resetFork, let npxPath = findNpxExecutable() {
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
        if target.kind == .github || resetFork || !updatedViaNpx || postNpxHash == preHash {
            let repo = target.repo
            let snapshot = try await fetchRepoTree(repo: repo)
            let folder = target.skillFolderPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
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
                if target.kind == .skillsSh {
                    updateLockfileHash(slug: slug, newHash: newSha)
                }
            }
        }

        let newContentHash = SkillScanner.computeDirectoryFingerprint(at: resolvedDir).contentHash
        let refreshedLock = target.kind == .skillsSh ? (lockEntry(for: slug) ?? target.lockEntry) : nil
        let now = PathUtils.isoTimestamp()

        let key = slug.lowercased()
        var index = versionStore.loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        history.provenance.kind = target.kind
        history.provenance.sourceRef = refreshedLock?.source ?? target.source
        history.provenance.skillPath = refreshedLock?.skillPath ?? target.skillPath
        history.provenance.installedHash = resolvedUpstreamSha ?? refreshedLock?.skillFolderHash ?? target.installedHash
        history.provenance.installedContentHash = newContentHash
        history.provenance.upstreamUpdatedAt = refreshedLock?.updatedAt ?? now
        history.provenance.upstreamHash = resolvedUpstreamSha ?? refreshedLock?.skillFolderHash ?? target.installedHash
        history.provenance.upstreamVersion = (resolvedUpstreamSha ?? refreshedLock?.skillFolderHash).map { String($0.prefix(7)) }
        history.provenance.checkedAt = now
        history.provenance.isForked = false
        if target.kind == .skillsSh {
            history.currentVersion = nil
            history.versions = []
        }
        index.skills[key] = history
        try versionStore.saveIndex(index)

        return versionStore.status(for: slug, skillDir: resolvedDir)
    }

    // MARK: - Marketplace Catalog Search, Preview & Install

    public func searchCatalog(query: String, limit: Int = 40) async throws -> SkillsShSearchResponse {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            return SkillsShSearchResponse(query: trimmed, skills: [], durationMs: 0)
        }
        let clampedLimit = max(1, min(limit, 100))
        var components = URLComponents(string: "https://skills.sh/api/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "limit", value: String(clampedLimit))
        ]
        guard let url = components?.url else {
            throw SkillsShError.networkFailed("Invalid search URL.")
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("SkillShelf/1.1", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SkillsShError.networkFailed("Invalid HTTP response from skills.sh.")
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 429 {
                throw SkillsShError.rateLimited("skills.sh")
            }
            throw SkillsShError.networkFailed("HTTP \(http.statusCode) from skills.sh.")
        }

        struct RawSearchResponse: Decodable {
            var query: String?
            var skills: [SkillsShCatalogSkill]?
            var duration_ms: Int?
        }
        let decoded = try JSONDecoder().decode(RawSearchResponse.self, from: data)
        return SkillsShSearchResponse(
            query: decoded.query ?? trimmed,
            skills: decoded.skills ?? [],
            durationMs: decoded.duration_ms
        )
    }

    /// Builds a live "Popular on skills.sh" list using parallel unauthenticated searches,
    /// deduplicated and sorted by install count.
    public func fetchPopularCatalog(limit: Int = 36) async throws -> SkillsShSearchResponse {
        let seedQueries = ["skills", "design", "react", "agent"]
        let perSeed = max(8, min(20, limit / 2))
        var merged: [String: SkillsShCatalogSkill] = [:]
        var firstError: Error?

        await withTaskGroup(of: Result<[SkillsShCatalogSkill], Error>.self) { group in
            for seed in seedQueries {
                group.addTask {
                    do {
                        let resp = try await searchCatalog(query: seed, limit: perSeed)
                        return .success(resp.skills)
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for await outcome in group {
                switch outcome {
                case .success(let items):
                    for item in items {
                        if let existing = merged[item.id] {
                            if item.installs > existing.installs { merged[item.id] = item }
                        } else {
                            merged[item.id] = item
                        }
                    }
                case .failure(let error):
                    if firstError == nil { firstError = error }
                }
            }
        }

        if merged.isEmpty, let firstError {
            throw firstError
        }
        let sorted = merged.values
            .sorted { a, b in
                if a.installs != b.installs { return a.installs > b.installs }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            .prefix(limit)
        return SkillsShSearchResponse(query: "", skills: Array(sorted), durationMs: nil)
    }

    public func fetchCatalogSkillPreview(for skill: SkillsShCatalogSkill) async throws -> SkillsShSkillPreview {
        if let domain = skill.wellKnownDomain {
            return try await fetchWellKnownSkillPreview(for: skill, domain: domain)
        }
        guard let repo = skill.githubRepoSlug else {
            throw SkillsShError.previewUnavailable("'\(skill.source)' is not a recognized GitHub repository or .well-known host.")
        }

        if let snapshot = try? await fetchRepoTreeCached(repo: repo),
           let located = await locateSkillInTree(snapshot: snapshot, repo: repo, skillId: skill.skillId) {
            let rawData = try await downloadRawGitHubFile(repo: repo, repoPath: located.skillMdPath)
            let rawText = String(data: rawData, encoding: .utf8) ?? ""
            return buildSkillPreview(
                skill: skill,
                skillPath: located.skillMdPath,
                folderPath: located.folderPath,
                folderHash: located.folderHash,
                rawText: rawText,
                files: located.files
            )
        }

        // Raw GitHub fallback (no GitHub API rate-limit) for standard layouts
        let candidates = [
            "skills/\(skill.skillId)/SKILL.md",
            "\(skill.skillId)/SKILL.md",
            ".agents/skills/\(skill.skillId)/SKILL.md",
            ".claude/skills/\(skill.skillId)/SKILL.md",
            "SKILL.md"
        ]
        for candidate in candidates {
            if let rawData = try? await downloadRawGitHubFile(repo: repo, repoPath: candidate),
               let rawText = String(data: rawData, encoding: .utf8),
               !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let folder = candidate == "SKILL.md"
                    ? ""
                    : (candidate as NSString).deletingLastPathComponent
                return buildSkillPreview(
                    skill: skill,
                    skillPath: candidate,
                    folderPath: folder,
                    folderHash: nil,
                    rawText: rawText,
                    files: ["SKILL.md"]
                )
            }
        }

        throw SkillsShError.previewUnavailable("Could not locate SKILL.md in \(repo).")
    }

    @discardableResult
    public func installCatalogSkill(
        _ skill: SkillsShCatalogSkill,
        preview: SkillsShSkillPreview? = nil,
        linkHarnesses: [String] = [],
        scanApps: [DetectedApp] = []
    ) async throws -> SkillsShInstallResult {
        let slug = sanitizeSkillSlug(skill.skillId)
        guard !slug.isEmpty else {
            throw SkillsShError.invalidSkillSlug(skill.skillId)
        }

        let fm = FileManager.default
        let state = store.loadState()
        let vaultRoot = PathUtils.expandTilde(
            state.syncSettings?.canonicalVaultPath ?? "~/.agents/skills",
            home: store.userHome
        )
        let targetDir = (vaultRoot as NSString).appendingPathComponent(slug)

        // Keep an invisible safety backup if a folder already exists at targetDir
        if fm.fileExists(atPath: targetDir) {
            let stamp = PathUtils.isoTimestamp()
                .replacingOccurrences(of: ":", with: "-")
                .replacingOccurrences(of: ".", with: "-")
            let backupPath = (store.backupsDir(for: slug) as NSString)
                .appendingPathComponent("pre-install-\(stamp)")
            try fm.createDirectory(atPath: store.backupsDir(for: slug), withIntermediateDirectories: true)
            try ShelfStore.copyDirectoryDereferencingSymlinks(from: targetDir, to: backupPath)
        }

        var usedNpxFallback = false
        var resolvedSkillPath: String? = preview?.skillPath
        var resolvedFolderHash: String? = preview?.folderHash
        var resolvedSourceType = "github"
        var resolvedSourceUrl: String? = skill.githubRepoSlug.map { "https://github.com/\($0).git" }

        if let repo = skill.githubRepoSlug {
            do {
                let snapshot = try await fetchRepoTreeCached(repo: repo)
                let located: LocatedRepoSkill
                if let preview,
                   snapshot.blobPaths.contains(preview.skillPath) {
                    let prefix = preview.folderPath.isEmpty ? "" : "\(preview.folderPath)/"
                    let files = snapshot.blobPaths.compactMap { path -> String? in
                        if prefix.isEmpty { return path }
                        guard path.hasPrefix(prefix) else { return nil }
                        let rel = String(path.dropFirst(prefix.count))
                        return rel.isEmpty ? nil : rel
                    }
                    let hash = preview.folderPath.isEmpty
                        ? snapshot.treeHashes["__ROOT__"]
                        : snapshot.treeHashes[preview.folderPath]
                    located = LocatedRepoSkill(
                        skillMdPath: preview.skillPath,
                        folderPath: preview.folderPath,
                        folderHash: hash,
                        files: files.sorted()
                    )
                } else if let found = await locateSkillInTree(snapshot: snapshot, repo: repo, skillId: skill.skillId) {
                    located = found
                } else {
                    throw SkillsShError.updateFailed("Could not locate '\(skill.skillId)' inside \(repo).")
                }

                try await stageAndReplaceDirectory(
                    repo: repo,
                    folderPath: located.folderPath,
                    relativeFiles: located.files,
                    destinationDir: targetDir
                )
                resolvedSkillPath = located.skillMdPath
                resolvedFolderHash = located.folderHash
            } catch {
                // Fall back to `npx skills add` if GitHub API is rate-limited or repo layout is unusual
                guard await installViaNpx(source: skill.source, skillId: skill.skillId) else {
                    throw error
                }
                usedNpxFallback = true
            }
        } else if let domain = skill.wellKnownDomain {
            resolvedSourceType = "well-known"
            resolvedSourceUrl = "https://\(domain)"
            do {
                let installedPath = try await installWellKnownSkill(
                    skill: skill,
                    domain: domain,
                    destinationDir: targetDir
                )
                resolvedSkillPath = installedPath
            } catch {
                guard await installViaNpx(source: "https://\(domain)", skillId: skill.skillId) else {
                    throw error
                }
                usedNpxFallback = true
            }
        } else {
            guard await installViaNpx(source: skill.source, skillId: skill.skillId) else {
                throw SkillsShError.updateFailed("Installing '\(skill.name)' from \(skill.source) requires `npx` (Node.js) on your Mac.")
            }
            usedNpxFallback = true
        }

        // Write/update ~/.agents/.skill-lock.json when installed natively
        if !usedNpxFallback {
            upsertLockfileEntry(
                slug: slug,
                source: skill.source,
                sourceType: resolvedSourceType,
                sourceUrl: resolvedSourceUrl,
                skillPath: resolvedSkillPath,
                skillFolderHash: resolvedFolderHash
            )
        }

        // Link requested local harnesses (skipping native ~/.agents/skills harnesses & cloud exports)
        let linked = linkInstalledSkill(
            slug: slug,
            vaultSkillDir: targetDir,
            targetHarnesses: linkHarnesses,
            scanApps: scanApps
        )

        // Record clean skills.sh provenance in versions.json immediately
        let versionStore = SkillVersionStore(store: store)
        let refreshedLock = lockEntry(for: slug)
        let now = PathUtils.isoTimestamp()
        let contentHash = SkillScanner.computeDirectoryFingerprint(at: targetDir).contentHash
        let key = slug.lowercased()
        var index = versionStore.loadIndex()
        var history = index.skills[key] ?? SkillVersionHistory(slug: slug)
        history.provenance.kind = .skillsSh
        history.provenance.sourceRef = refreshedLock?.source ?? skill.source
        history.provenance.skillPath = refreshedLock?.skillPath ?? resolvedSkillPath
        history.provenance.installedHash = resolvedFolderHash ?? refreshedLock?.skillFolderHash
        history.provenance.installedContentHash = contentHash
        history.provenance.upstreamUpdatedAt = refreshedLock?.updatedAt ?? now
        history.provenance.upstreamHash = resolvedFolderHash ?? refreshedLock?.skillFolderHash
        history.provenance.checkedAt = now
        history.provenance.isForked = false
        history.currentVersion = nil
        history.versions = []
        index.skills[key] = history
        try versionStore.saveIndex(index)

        let summary = versionStore.status(for: slug, skillDir: targetDir)
        return SkillsShInstallResult(
            slug: slug,
            installedPath: targetDir,
            linkedHarnesses: linked,
            usedNpxFallback: usedNpxFallback,
            versionSummary: summary
        )
    }

    // MARK: - Helpers

    private struct LocatedRepoSkill {
        var skillMdPath: String
        var folderPath: String
        var folderHash: String?
        var files: [String]
    }

    struct RepoTreeSnapshot: Sendable {
        var treeHashes: [String: String]
        var blobPaths: [String]
        var blobHashes: [String: String] = [:]
    }

    private actor RepoTreeCache {
        static let shared = RepoTreeCache()
        private var entries: [String: (fetchedAt: Date, snapshot: RepoTreeSnapshot)] = [:]

        func get(_ repo: String) -> RepoTreeSnapshot? {
            guard let hit = entries[repo], Date().timeIntervalSince(hit.fetchedAt) < 600 else {
                return nil
            }
            return hit.snapshot
        }

        func set(_ repo: String, snapshot: RepoTreeSnapshot) {
            entries[repo] = (Date(), snapshot)
        }
    }

    struct RepoMetadata: Sendable, Codable, Hashable {
        var stars: Int
        var isFork: Bool
    }

    private actor RepoMetadataCache {
        static let shared = RepoMetadataCache()
        private var entries: [String: (fetchedAt: Date, metadata: RepoMetadata)] = [:]

        func get(_ repo: String) -> RepoMetadata? {
            guard let hit = entries[repo.lowercased()], Date().timeIntervalSince(hit.fetchedAt) < 1800 else {
                return nil
            }
            return hit.metadata
        }

        func set(_ repo: String, metadata: RepoMetadata) {
            entries[repo.lowercased()] = (Date(), metadata)
        }
    }

    func fetchRepoMetadataCached(repo: String) async throws -> RepoMetadata {
        if session === URLSession.shared, let cached = await RepoMetadataCache.shared.get(repo) {
            return cached
        }
        guard let url = URL(string: "https://api.github.com/repos/\(repo)") else {
            throw SkillsShError.invalidRepositorySource(repo)
        }
        let data = try await githubGet(url: url)
        struct RawRepo: Decodable {
            var stargazers_count: Int?
            var fork: Bool?
        }
        let decoded = try JSONDecoder().decode(RawRepo.self, from: data)
        let meta = RepoMetadata(stars: decoded.stargazers_count ?? 0, isFork: decoded.fork ?? false)
        if session === URLSession.shared {
            await RepoMetadataCache.shared.set(repo, metadata: meta)
        }
        return meta
    }

    func fetchRepoTreeCached(repo: String) async throws -> RepoTreeSnapshot {
        // Only cache when using URLSession.shared so isolated URLProtocol unit tests stay deterministic
        if session === URLSession.shared, let cached = await RepoTreeCache.shared.get(repo) {
            return cached
        }
        let fresh = try await fetchRepoTree(repo: repo)
        if session === URLSession.shared {
            await RepoTreeCache.shared.set(repo, snapshot: fresh)
        }
        return fresh
    }

    private func locateSkillInTree(
        snapshot: RepoTreeSnapshot,
        repo: String,
        skillId: String
    ) async -> LocatedRepoSkill? {
        let lowerId = skillId.lowercased()
        let skillMdPaths = snapshot.blobPaths.filter {
            $0 == "SKILL.md" || $0.hasSuffix("/SKILL.md")
        }

        func makeLocated(for mdPath: String) -> LocatedRepoSkill {
            let folder = mdPath == "SKILL.md"
                ? ""
                : (mdPath as NSString).deletingLastPathComponent
            let prefix = folder.isEmpty ? "" : "\(folder)/"
            let files = snapshot.blobPaths.compactMap { path -> String? in
                if prefix.isEmpty { return path }
                guard path.hasPrefix(prefix) else { return nil }
                let rel = String(path.dropFirst(prefix.count))
                return rel.isEmpty ? nil : rel
            }.sorted()
            let hash = folder.isEmpty
                ? snapshot.treeHashes["__ROOT__"]
                : snapshot.treeHashes[folder]
            return LocatedRepoSkill(
                skillMdPath: mdPath,
                folderPath: folder,
                folderHash: hash,
                files: files
            )
        }

        // 1. Preferred canonical locations
        let preferred = [
            "skills/\(lowerId)/skill.md",
            "\(lowerId)/skill.md",
            ".agents/skills/\(lowerId)/skill.md",
            ".claude/skills/\(lowerId)/skill.md"
        ]
        for pref in preferred {
            if let hit = skillMdPaths.first(where: { $0.lowercased() == pref }) {
                return makeLocated(for: hit)
            }
        }

        // 2. Any folder whose basename matches skillId (preferring shallowest path)
        let folderMatches = skillMdPaths.filter { mdPath in
            let folder = (mdPath as NSString).deletingLastPathComponent
            let base = (folder as NSString).lastPathComponent.lowercased()
            return !base.isEmpty && base == lowerId
        }.sorted { a, b in
            a.split(separator: "/").count < b.split(separator: "/").count
        }
        if let hit = folderMatches.first {
            return makeLocated(for: hit)
        }

        // 3. Single-skill repo
        if skillMdPaths.count == 1, let only = skillMdPaths.first {
            return makeLocated(for: only)
        }

        // 4. Inspect up to 6 SKILL.md files to match frontmatter `name:`
        for mdPath in skillMdPaths.prefix(6) {
            if let raw = try? await downloadRawGitHubFile(repo: repo, repoPath: mdPath),
               let text = String(data: raw, encoding: .utf8) {
                let parsed = FrontmatterParser.parse(text)
                if let name = parsed.data["name"]?.stringValue?.lowercased(),
                   name == lowerId {
                    return makeLocated(for: mdPath)
                }
            }
        }
        return nil
    }

    private func downloadRawGitHubFile(repo: String, repoPath: String) async throws -> Data {
        guard let encodedPath = repoPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let rawUrl = URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(encodedPath)")
        else {
            throw SkillsShError.invalidRepositorySource(repo)
        }
        return try await githubGet(url: rawUrl, acceptRaw: true)
    }

    private struct WellKnownIndexResponse: Decodable {
        struct Entry: Decodable {
            var name: String
            var description: String?
            var files: [String]?
        }
        var skills: [Entry]?
    }

    private func fetchWellKnownEntry(domain: String, skillId: String) async throws -> WellKnownIndexResponse.Entry {
        guard let indexUrl = URL(string: "https://\(domain)/.well-known/skills/index.json") else {
            throw SkillsShError.invalidRepositorySource(domain)
        }
        let data = try await publicGet(url: indexUrl)
        let decoded = try JSONDecoder().decode(WellKnownIndexResponse.self, from: data)
        let entries = decoded.skills ?? []
        let lower = skillId.lowercased()
        if let exact = entries.first(where: { $0.name.lowercased() == lower }) {
            return exact
        }
        throw SkillsShError.previewUnavailable("'\(skillId)' was not listed in https://\(domain)/.well-known/skills/index.json.")
    }

    private func fetchWellKnownSkillPreview(for skill: SkillsShCatalogSkill, domain: String) async throws -> SkillsShSkillPreview {
        let entry = try await fetchWellKnownEntry(domain: domain, skillId: skill.skillId)
        let encodedName = entry.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.name
        guard let mdUrl = URL(string: "https://\(domain)/.well-known/skills/\(encodedName)/SKILL.md") else {
            throw SkillsShError.invalidRepositorySource(domain)
        }
        let rawData = try await publicGet(url: mdUrl)
        let rawText = String(data: rawData, encoding: .utf8) ?? ""
        var files = (entry.files ?? []).sorted()
        if !files.contains("SKILL.md") {
            files.insert("SKILL.md", at: 0)
        }
        return buildSkillPreview(
            skill: skill,
            skillPath: ".well-known/skills/\(entry.name)/SKILL.md",
            folderPath: ".well-known/skills/\(entry.name)",
            folderHash: nil,
            rawText: rawText,
            files: files
        )
    }

    private func installWellKnownSkill(
        skill: SkillsShCatalogSkill,
        domain: String,
        destinationDir: String
    ) async throws -> String {
        let entry = try await fetchWellKnownEntry(domain: domain, skillId: skill.skillId)
        var files = entry.files ?? []
        if !files.contains("SKILL.md") {
            files.insert("SKILL.md", at: 0)
        }
        let encodedName = entry.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.name
        let fm = FileManager.default
        let tempStage = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-wellknown-\(UUID().uuidString)")
        defer { try? fm.removeItem(atPath: tempStage) }
        try fm.createDirectory(atPath: tempStage, withIntermediateDirectories: true)

        for relPath in files {
            let components = relPath.split(separator: "/")
            guard !relPath.hasPrefix("/"),
                  !components.contains(".."),
                  !components.contains(".")
            else { continue }
            guard let encodedFile = relPath.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  let fileUrl = URL(string: "https://\(domain)/.well-known/skills/\(encodedName)/\(encodedFile)")
            else { continue }
            let data = try await publicGet(url: fileUrl)
            let stagedPath = (tempStage as NSString).appendingPathComponent(relPath)
            try fm.createDirectory(atPath: (stagedPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try ZipArchiveWriter.writeDataAtomically(data, to: stagedPath)
        }

        let stagedMd = (tempStage as NSString).appendingPathComponent("SKILL.md")
        guard fm.fileExists(atPath: stagedMd) else {
            throw SkillsShError.networkFailed("Well-known skill bundle from \(domain) is missing SKILL.md.")
        }

        try fm.createDirectory(atPath: destinationDir, withIntermediateDirectories: true)
        let existingItems = try fm.contentsOfDirectory(atPath: destinationDir)
        for item in existingItems {
            try fm.removeItem(atPath: (destinationDir as NSString).appendingPathComponent(item))
        }
        let stagedItems = try fm.contentsOfDirectory(atPath: tempStage)
        for item in stagedItems {
            try fm.copyItem(
                atPath: (tempStage as NSString).appendingPathComponent(item),
                toPath: (destinationDir as NSString).appendingPathComponent(item)
            )
        }
        return ".well-known/skills/\(entry.name)/SKILL.md"
    }

    private func buildSkillPreview(
        skill: SkillsShCatalogSkill,
        skillPath: String,
        folderPath: String,
        folderHash: String?,
        rawText: String,
        files: [String]
    ) -> SkillsShSkillPreview {
        let parsed = FrontmatterParser.parse(rawText)
        let declaredName = parsed.data["name"]?.stringValue
        let description = parsed.data["description"]?.stringValue
        let declaredVersion = FrontmatterParser.extractVersion(from: parsed.data)
        let meta: [String: JSONValue]?
        if case .object(let dict) = parsed.data["metadata"] {
            meta = dict
        } else {
            meta = nil
        }
        let author = meta?["author"]?.stringValue ?? parsed.data["author"]?.stringValue
        let license = parsed.data["license"]?.stringValue ?? meta?["license"]?.stringValue
        let lineCount = rawText.isEmpty ? 0 : rawText.components(separatedBy: .newlines).count
        return SkillsShSkillPreview(
            skill: skill,
            skillPath: skillPath,
            folderPath: folderPath,
            folderHash: folderHash,
            declaredName: declaredName,
            description: description,
            declaredVersion: declaredVersion,
            author: author,
            license: license,
            markdownBody: parsed.body,
            rawSkillMarkdown: rawText,
            lineCount: lineCount,
            files: files
        )
    }

    private func stageAndReplaceDirectory(
        repo: String,
        folderPath: String,
        relativeFiles: [String],
        destinationDir: String
    ) async throws {
        guard relativeFiles.contains("SKILL.md") else {
            throw SkillsShError.networkFailed("Upstream skill directory is missing SKILL.md.")
        }
        let fm = FileManager.default
        let tempStage = (NSTemporaryDirectory() as NSString)
            .appendingPathComponent("skillshelf-install-\(UUID().uuidString)")
        defer { try? fm.removeItem(atPath: tempStage) }
        try fm.createDirectory(atPath: tempStage, withIntermediateDirectories: true)

        let prefix = folderPath.isEmpty ? "" : "\(folderPath)/"
        for relPath in relativeFiles {
            let components = relPath.split(separator: "/")
            guard !relPath.hasPrefix("/"),
                  !components.contains(".."),
                  !components.contains(".")
            else { continue }
            let repoPath = "\(prefix)\(relPath)"
            let data = try await downloadRawGitHubFile(repo: repo, repoPath: repoPath)
            let stagedPath = (tempStage as NSString).appendingPathComponent(relPath)
            let parentDir = (stagedPath as NSString).deletingLastPathComponent
            try fm.createDirectory(atPath: parentDir, withIntermediateDirectories: true)
            try ZipArchiveWriter.writeDataAtomically(data, to: stagedPath)
        }

        // Replace directory contents in place so any existing symlinks to `destinationDir` remain valid.
        try fm.createDirectory(atPath: destinationDir, withIntermediateDirectories: true)
        let existingItems = try fm.contentsOfDirectory(atPath: destinationDir)
        for item in existingItems {
            let itemPath = (destinationDir as NSString).appendingPathComponent(item)
            try fm.removeItem(atPath: itemPath)
        }
        let stagedItems = try fm.contentsOfDirectory(atPath: tempStage)
        for item in stagedItems {
            let src = (tempStage as NSString).appendingPathComponent(item)
            let dst = (destinationDir as NSString).appendingPathComponent(item)
            try fm.copyItem(atPath: src, toPath: dst)
        }
    }

    private func installViaNpx(source: String, skillId: String) async -> Bool {
        guard let npxPath = findNpxExecutable() else { return false }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: npxPath)
        proc.arguments = ["-y", "skills", "add", source, "-s", skillId, "-g", "-y"]
        var env = ProcessInfo.processInfo.environment
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = env["PATH"].map { "\($0):\(extraPath)" } ?? extraPath
        proc.environment = env
        proc.standardError = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        guard (try? proc.run()) != nil else { return false }
        return await waitForUpdateProcess(proc, timeout: .seconds(45))
    }

    private func sanitizeSkillSlug(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != ".",
              trimmed != "..",
              !trimmed.contains("/"),
              !trimmed.contains("\\")
        else { return "" }
        return trimmed
    }

    private func linkInstalledSkill(
        slug: String,
        vaultSkillDir: String,
        targetHarnesses: [String],
        scanApps: [DetectedApp]
    ) -> [String] {
        guard !targetHarnesses.isEmpty else { return [] }
        let fm = FileManager.default
        let knownByKey = Dictionary(
            uniqueKeysWithValues: HarnessCatalog.knownApps(home: store.userHome).map { ($0.key, $0) }
        )
        let scanByKey = Dictionary(uniqueKeysWithValues: scanApps.map { ($0.key, $0) })
        var linked: [String] = []

        for harnessKey in targetHarnesses {
            if HarnessCatalog.nativeSharedAgentsApps.contains(harnessKey) {
                linked.append(harnessKey)
                continue
            }
            if HarnessCatalog.cloudExportHarnessKeys.contains(harnessKey) {
                continue
            }
            let appFolder: String
            if let detected = scanByKey[harnessKey] {
                guard detected.deliveryKind == .localDir else { continue }
                appFolder = PathUtils.expandTilde(detected.path, home: store.userHome)
            } else if let known = knownByKey[harnessKey] {
                guard known.deliveryKind == .localDir else { continue }
                appFolder = known.globalPath
            } else {
                continue
            }
            do {
                try fm.createDirectory(atPath: appFolder, withIntermediateDirectories: true)
                let linkPath = (appFolder as NSString).appendingPathComponent(slug)
                if ShelfStore.isSymbolicLink(atPath: linkPath) {
                    try fm.removeItem(atPath: linkPath)
                }
                if !fm.fileExists(atPath: linkPath) {
                    try fm.createSymbolicLink(atPath: linkPath, withDestinationPath: vaultSkillDir)
                }
                linked.append(harnessKey)
            } catch {
                continue
            }
        }
        return linked
    }

    private func upsertLockfileEntry(
        slug: String,
        source: String,
        sourceType: String,
        sourceUrl: String?,
        skillPath: String?,
        skillFolderHash: String?
    ) {
        let fm = FileManager.default
        let lockDir = (globalLockfilePath as NSString).deletingLastPathComponent
        try? fm.createDirectory(atPath: lockDir, withIntermediateDirectories: true)

        let lockUrl = URL(fileURLWithPath: globalLockfilePath)
        var root: [String: Any]
        if let existingData = try? Data(contentsOf: lockUrl),
           let parsed = (try? JSONSerialization.jsonObject(with: existingData)) as? [String: Any] {
            root = parsed
        } else {
            root = ["version": 3, "skills": [String: Any]()]
        }

        var skills = (root["skills"] as? [String: Any]) ?? [:]
        let key = skills.keys.first { $0.lowercased() == slug.lowercased() } ?? slug
        var entry = (skills[key] as? [String: Any]) ?? [:]
        let now = PathUtils.isoTimestamp()

        entry["source"] = source
        entry["sourceType"] = sourceType
        if let sourceUrl { entry["sourceUrl"] = sourceUrl }
        if let skillPath { entry["skillPath"] = skillPath }
        if let skillFolderHash { entry["skillFolderHash"] = skillFolderHash }
        if entry["installedAt"] == nil { entry["installedAt"] = now }
        entry["updatedAt"] = now

        skills[key] = entry
        root["skills"] = skills
        if root["version"] == nil { root["version"] = 3 }

        if let data = try? JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) {
            try? ZipArchiveWriter.writeDataAtomically(data, to: globalLockfilePath)
        }
    }

    private func fetchRepoTreeHashes(repo: String) async throws -> [String: String] {
        try await fetchRepoTree(repo: repo).treeHashes
    }

    func fetchRepoTree(repo: String) async throws -> RepoTreeSnapshot {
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
        var blobHashes: [String: String] = [:]
        for item in decoded.tree {
            if item.type == "tree" {
                map[item.path] = item.sha
            } else if item.type == "blob" {
                blobs.append(item.path)
                blobHashes[item.path] = item.sha
            }
        }
        return RepoTreeSnapshot(treeHashes: map, blobPaths: blobs, blobHashes: blobHashes)
    }

    /// Unauthenticated HTTP GET for third-party `.well-known/skills` hosts.
    /// Never attaches `GITHUB_TOKEN` or sends cookies.
    private func publicGet(url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.httpShouldHandleCookies = false
        request.setValue("SkillShelf/1.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SkillsShError.networkFailed("Invalid HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw SkillsShError.networkFailed("HTTP \(http.statusCode) from \(url.host ?? "remote host").")
        }
        return data
    }

    func githubGet(url: URL, acceptRaw: Bool = false) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("SkillShelf/1.0", forHTTPHeaderField: "User-Agent")
        if !acceptRaw {
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }
        let isGitHubHost = url.scheme?.lowercased() == "https"
            && Self.allowedGitHubAuthHosts.contains(url.host?.lowercased() ?? "")
        let envToken = ProcessInfo.processInfo.environment["GITHUB_TOKEN"]
        let resolvedToken: String? = {
            if let githubTokenOverride, !githubTokenOverride.isEmpty { return githubTokenOverride }
            if let envToken, !envToken.isEmpty { return envToken }
            if session === URLSession.shared { return CachedGhTokenBox.shared.get() }
            return nil
        }()
        if isGitHubHost, let resolvedToken, !resolvedToken.isEmpty {
            request.setValue("Bearer \(resolvedToken)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw SkillsShError.networkFailed("Invalid HTTP response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
            if http.statusCode == 429 || (http.statusCode == 403 && remaining == "0") {
                throw SkillsShError.rateLimited(url.host ?? "GitHub")
            }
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
