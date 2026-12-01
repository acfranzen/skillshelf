import Foundation
import CryptoKit

public enum GitHubMatchMethod: String, Codable, Sendable, Hashable {
    case gitRemote = "git_remote"
    case claudeMarketplace = "claude_marketplace"
    case frontmatter = "frontmatter"
    case skillsShContent = "skills_sh_content"
    case githubSearchContent = "github_search_content"
    case manual = "manual"
}

public struct GitHubSiblingMatch: Codable, Sendable, Hashable, Identifiable {
    public var id: String { slug.lowercased() }
    public var slug: String
    public var skillPath: String
    public var treeHash: String?

    public init(slug: String, skillPath: String, treeHash: String?) {
        self.slug = slug
        self.skillPath = skillPath
        self.treeHash = treeHash
    }
}

public struct GitHubRepoCandidate: Codable, Sendable, Hashable, Identifiable {
    public var id: String { "\(repo.lowercased()):\(skillPath)" }
    public var repo: String
    public var skillPath: String
    public var treeHash: String?
    public var confidence: Int
    public var exactMatch: Bool
    public var method: GitHubMatchMethod
    public var stars: Int?
    public var installs: Int?
    public var reason: String
    public var siblings: [GitHubSiblingMatch]

    public var repoUrl: URL? {
        URL(string: "https://github.com/\(repo)")
    }

    public var skillFileUrl: URL? {
        let trimmed = skillPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return repoUrl }
        return URL(string: "https://github.com/\(repo)/blob/HEAD/\(encoded)")
    }

    public init(
        repo: String,
        skillPath: String,
        treeHash: String? = nil,
        confidence: Int,
        exactMatch: Bool,
        method: GitHubMatchMethod,
        stars: Int? = nil,
        installs: Int? = nil,
        reason: String,
        siblings: [GitHubSiblingMatch] = []
    ) {
        self.repo = repo
        self.skillPath = skillPath
        self.treeHash = treeHash
        self.confidence = confidence
        self.exactMatch = exactMatch
        self.method = method
        self.stars = stars
        self.installs = installs
        self.reason = reason
        self.siblings = siblings
    }
}

public struct SkillContentSimilarity: Sendable, Hashable {
    public var exactMatch: Bool
    public var jaccard: Double
    public var overlap: Double

    public var passesMatchGate: Bool {
        exactMatch || jaccard >= 0.45 || (jaccard >= 0.30 && overlap >= 0.80)
    }

    public init(exactMatch: Bool, jaccard: Double, overlap: Double) {
        self.exactMatch = exactMatch
        self.jaccard = jaccard
        self.overlap = overlap
    }
}

public enum GitHubMatchError: LocalizedError, Sendable {
    case invalidRepositoryInput(String)
    case skillMarkdownNotFoundInRepo(repo: String)
    case localSkillMarkdownMissing(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRepositoryInput(let raw):
            return "Could not parse '\(raw)' as a GitHub repository (expected owner/repo or https://github.com/owner/repo)."
        case .skillMarkdownNotFoundInRepo(let repo):
            return "No SKILL.md was found in \(repo)."
        case .localSkillMarkdownMissing(let path):
            return "Local SKILL.md not found at \(path)."
        }
    }
}

/// Discovers and content-verifies GitHub repositories for locally installed skills using:
/// 1. Local deterministic metadata (`.git/config`, Claude Code plugin marketplaces, frontmatter/plugin.json URLs)
/// 2. Remote candidate search (`skills.sh/api/search`, fallback `api.github.com/search/repositories`)
/// 3. Token Jaccard + containment overlap verification against remote `SKILL.md` so private/custom skills
///    never receive false-positive suggestions.
public struct GitHubSkillMatcher: Sendable {
    /// Minimum GitHub star count required for remote-discovered suggestions (not declared in local `.git`/plugin metadata).
    /// Prevents personal dotfiles copies and low-signal mirror repos from being suggested.
    public static let minimumRemoteSuggestionStars = 50

    public let store: ShelfStore
    private let client: SkillsShClient

    public init(store: ShelfStore = ShelfStore()) {
        self.store = store
        self.client = SkillsShClient(store: store)
    }

    init(store: ShelfStore, session: URLSession, githubTokenOverride: String? = nil) {
        self.store = store
        self.client = SkillsShClient(store: store, session: session, githubTokenOverride: githubTokenOverride)
    }

    // MARK: - Content Similarity & Confidence Scoring

    public static func computeContentSimilarity(localText: String, remoteText: String) -> SkillContentSimilarity {
        let trimmedLocal = localText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRemote = remoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedLocal.isEmpty && trimmedLocal == trimmedRemote {
            return SkillContentSimilarity(exactMatch: true, jaccard: 1.0, overlap: 1.0)
        }

        let localTokens = contentTokens(from: trimmedLocal)
        let remoteTokens = contentTokens(from: trimmedRemote)
        guard !localTokens.isEmpty, !remoteTokens.isEmpty else {
            return SkillContentSimilarity(exactMatch: false, jaccard: 0.0, overlap: 0.0)
        }

        let intersectionCount = localTokens.intersection(remoteTokens).count
        let unionCount = localTokens.union(remoteTokens).count
        let minCount = min(localTokens.count, remoteTokens.count)

        let jaccard = Double(intersectionCount) / Double(max(1, unionCount))
        let overlap = Double(intersectionCount) / Double(max(1, minCount))
        return SkillContentSimilarity(exactMatch: false, jaccard: jaccard, overlap: overlap)
    }

    public static func confidenceScore(
        similarity: SkillContentSimilarity,
        method: GitHubMatchMethod,
        slugMatchesFolder: Bool
    ) -> Int {
        if similarity.exactMatch {
            return method == .gitRemote ? 100 : 99
        }
        let blended = max(similarity.jaccard, 0.40 * similarity.jaccard + 0.60 * similarity.overlap)
        var score = Int((blended * 100.0).rounded())
        switch method {
        case .gitRemote, .claudeMarketplace:
            score += 4
        case .frontmatter:
            score += 2
        case .skillsShContent, .githubSearchContent, .manual:
            break
        }
        if slugMatchesFolder {
            score += 3
        }
        return min(97, max(65, score))
    }

    private static func contentTokens(from text: String) -> Set<String> {
        let stripped = stripFrontmatter(from: text).lowercased()
        var tokens = Set<String>()
        var current = ""
        for scalar in stripped.unicodeScalars {
            let isAsciiAlphaNum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isAsciiAlphaNum {
                current.unicodeScalars.append(scalar)
            } else {
                if current.count >= 4 {
                    tokens.insert(current)
                }
                current.removeAll(keepingCapacity: true)
            }
        }
        if current.count >= 4 {
            tokens.insert(current)
        }
        return tokens
    }

    private static func stripFrontmatter(from text: String) -> String {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return text }
        let lines = text.components(separatedBy: .newlines)
        guard lines.count > 2 else { return text }
        for idx in 1..<lines.count {
            if lines[idx].trimmingCharacters(in: .whitespaces) == "---" {
                return lines[(idx + 1)...].joined(separator: "\n")
            }
        }
        return text
    }

    public enum MatchLookupOutcome: Sendable, Hashable {
        case matched(GitHubRepoCandidate)
        case noMatch
        case rateLimited
    }

    // MARK: - Main Discovery Pipeline

    /// Finds the highest-confidence content-verified GitHub repository candidate for a local skill.
    /// Returns `nil` when no candidate passes content verification (preventing false positives on custom skills).
    public func findBestMatch(
        slug: String,
        skillDir: String,
        variantDirs: [String] = [],
        dismissedRepos: Set<String> = [],
        otherUnlinkedSlugs: [String] = []
    ) async -> GitHubRepoCandidate? {
        switch await findBestMatchOutcome(
            slug: slug,
            skillDir: skillDir,
            variantDirs: variantDirs,
            dismissedRepos: dismissedRepos,
            otherUnlinkedSlugs: otherUnlinkedSlugs
        ) {
        case .matched(let candidate): return candidate
        case .noMatch, .rateLimited: return nil
        }
    }

    public func hasLocalSignals(
        slug: String,
        skillDir: String,
        variantDirs: [String] = []
    ) -> Bool {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localSkillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        let localText = (try? String(contentsOfFile: localSkillMdPath, encoding: .utf8)) ?? ""
        let allDirs = [resolvedDir] + variantDirs.map { PathUtils.expandTilde($0, home: store.userHome) }
        return !detectLocalSignals(slug: slug, candidateDirs: allDirs, localSkillText: localText).isEmpty
    }

    public func findBestMatchOutcome(
        slug: String,
        skillDir: String,
        variantDirs: [String] = [],
        dismissedRepos: Set<String> = [],
        otherUnlinkedSlugs: [String] = [],
        includeGitHubRepoSearch: Bool = true
    ) async -> MatchLookupOutcome {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localSkillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        guard let localText = try? String(contentsOfFile: localSkillMdPath, encoding: .utf8),
              !localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return .noMatch
        }

        let allDirs = ([resolvedDir] + variantDirs.map { PathUtils.expandTilde($0, home: store.userHome) })
        let lowerDismissed = Set(dismissedRepos.map { $0.lowercased() })

        struct RawProposal {
            var repo: String
            var method: GitHubMatchMethod
            var preferredSubpath: String?
            var stars: Int?
            var installs: Int?
        }

        var checkedRepos = Set<String>()
        var bestCandidate: GitHubRepoCandidate?

        func isRateLimitError(_ error: Error) -> Bool {
            if case SkillsShError.rateLimited = error { return true }
            return error.localizedDescription.contains("HTTP 429")
        }

        func evaluate(_ proposal: RawProposal) async -> MatchLookupOutcome {
            let repoKey = proposal.repo.lowercased()
            guard !lowerDismissed.contains(repoKey), !checkedRepos.contains(repoKey) else {
                return .noMatch
            }
            checkedRepos.insert(repoKey)

            // For remote-discovered candidates (not locally declared in .git / plugin.json / Claude marketplace),
            // require a non-fork repository with at least `minimumRemoteSuggestionStars` stars.
            var resolvedStars = proposal.stars
            let isRemoteDiscovery = (proposal.method == .skillsShContent || proposal.method == .githubSearchContent)
            if isRemoteDiscovery {
                do {
                    let meta = try await client.fetchRepoMetadataCached(repo: proposal.repo)
                    resolvedStars = meta.stars
                    if meta.isFork || meta.stars < Self.minimumRemoteSuggestionStars {
                        return .noMatch
                    }
                } catch {
                    if isRateLimitError(error) { return .rateLimited }
                    return .noMatch
                }
            }

            let snapshot: SkillsShClient.RepoTreeSnapshot
            do {
                snapshot = try await client.fetchRepoTreeCached(repo: proposal.repo)
            } catch {
                return isRateLimitError(error) ? .rateLimited : .noMatch
            }

            guard let skillPath = Self.locateBestSkillPath(
                in: snapshot.blobPaths,
                slug: slug,
                preferredSubpath: proposal.preferredSubpath
            ) else {
                return .noMatch
            }

            let remoteText: String
            do {
                guard let fetched = try await fetchRemoteSkillMarkdown(repo: proposal.repo, path: skillPath) else {
                    return .noMatch
                }
                remoteText = fetched
            } catch {
                return isRateLimitError(error) ? .rateLimited : .noMatch
            }

            let similarity = Self.computeContentSimilarity(localText: localText, remoteText: remoteText)
            guard similarity.passesMatchGate else {
                return .noMatch
            }

            let folder = Self.folderPath(for: skillPath)
            let folderName = folder.isEmpty ? "" : (folder as NSString).lastPathComponent.lowercased()
            let slugMatchesFolder = folderName == slug.lowercased()
            let fullFolderExact = similarity.exactMatch
                && Self.folderMatchesRemoteTree(localDir: resolvedDir, remoteFolder: folder, snapshot: snapshot)
            let confidence = Self.confidenceScore(
                similarity: similarity,
                method: proposal.method,
                slugMatchesFolder: slugMatchesFolder
            )
            let treeHash = folder.isEmpty ? snapshot.treeHashes["__ROOT__"] : snapshot.treeHashes[folder]
            let siblings = Self.findSiblingMatches(
                in: snapshot,
                excludingSlug: slug,
                otherUnlinkedSlugs: otherUnlinkedSlugs
            )

            let reason = Self.formatMatchReason(
                exactMatch: fullFolderExact,
                method: proposal.method,
                stars: resolvedStars,
                installs: proposal.installs
            )

            return .matched(GitHubRepoCandidate(
                repo: proposal.repo,
                skillPath: skillPath,
                treeHash: treeHash,
                confidence: confidence,
                exactMatch: fullFolderExact,
                method: proposal.method,
                stars: resolvedStars,
                installs: proposal.installs,
                reason: reason,
                siblings: siblings
            ))
        }

        // Phase 1: Local deterministic signals (.git/config, Claude marketplaces, frontmatter/plugin.json)
        // If a locally declared repository passes content verification, trust it over any remote mirror search.
        let localSignals = detectLocalSignals(slug: slug, candidateDirs: allDirs, localSkillText: localText)
        for signal in localSignals {
            if Task.isCancelled { return .noMatch }
            switch await evaluate(RawProposal(
                repo: signal.repo,
                method: signal.method,
                preferredSubpath: signal.preferredSubpath,
                stars: nil,
                installs: nil
            )) {
            case .matched(let hit):
                if hit.exactMatch { return .matched(hit) }
                if bestCandidate == nil || hit.confidence > bestCandidate!.confidence {
                    bestCandidate = hit
                }
            case .rateLimited:
                return bestCandidate.map { .matched($0) } ?? .rateLimited
            case .noMatch:
                break
            }
        }
        if let best = bestCandidate {
            return .matched(best)
        }

        // Phase 2: skills.sh search API (ordered by popularity/installs).
        // Never allow a low-install stale mirror/copy repo to override a canonical high-install repo
        // that already passed content verification.
        do {
            let searchResp = try await client.searchCatalog(query: slug, limit: 8)
            let lowerSlug = slug.lowercased()
            let exactMatches = searchResp.skills
                .filter { $0.skillId.lowercased() == lowerSlug || $0.name.lowercased() == lowerSlug }
                .sorted { $0.installs > $1.installs }
            var seenInSearch = Set<String>()
            var proposals: [RawProposal] = []
            for entry in exactMatches {
                guard let repo = entry.githubRepoSlug else { continue }
                guard !Self.isNonUpstreamMirrorOrLeakRepo(repo) else { continue }
                let key = repo.lowercased()
                guard !seenInSearch.contains(key), !lowerDismissed.contains(key) else { continue }
                seenInSearch.insert(key)
                proposals.append(RawProposal(
                    repo: repo,
                    method: .skillsShContent,
                    preferredSubpath: nil,
                    stars: nil,
                    installs: entry.installs
                ))
                if proposals.count >= 4 { break }
            }

            for proposal in proposals {
                if Task.isCancelled { return .noMatch }
                switch await evaluate(proposal) {
                case .matched(let hit):
                    if let existing = bestCandidate {
                        let existingInstalls = existing.installs ?? 0
                        let candidateInstalls = hit.installs ?? 0
                        // Keep the canonical popular repo over a small mirror (<5x installs) even if the mirror is stale-exact
                        if existingInstalls >= max(100, candidateInstalls * 5) {
                            continue
                        }
                        if hit.confidence > existing.confidence {
                            bestCandidate = hit
                        }
                    } else {
                        bestCandidate = hit
                        // If the top-ranked canonical repo passes content verification, stop immediately
                        // instead of crawling low-install copies looking for a stale byte-exact match.
                        if (hit.installs ?? 0) >= 100 || hit.exactMatch {
                            return .matched(hit)
                        }
                    }
                case .rateLimited:
                    return bestCandidate.map { .matched($0) } ?? .rateLimited
                case .noMatch:
                    break
                }
            }
        } catch {
            if isRateLimitError(error) { return .rateLimited }
        }
        if let best = bestCandidate {
            return .matched(best)
        }

        // Phase 3: Public GitHub repository search fallback (for repos not indexed on skills.sh; on-demand only)
        guard includeGitHubRepoSearch else {
            return .noMatch
        }
        let ghRepos: [GitHubRepoSearchItem]
        do {
            ghRepos = try await searchGitHubRepositories(slug: slug, limit: 4)
        } catch {
            return isRateLimitError(error) ? .rateLimited : .noMatch
        }
        for item in ghRepos {
            if Task.isCancelled { return .noMatch }
            guard !Self.isNonUpstreamMirrorOrLeakRepo(item.fullName) else { continue }
            switch await evaluate(RawProposal(
                repo: item.fullName,
                method: .githubSearchContent,
                preferredSubpath: nil,
                stars: item.stars,
                installs: nil
            )) {
            case .matched(let hit):
                if hit.exactMatch || item.stars >= 100 {
                    return .matched(hit)
                }
                if bestCandidate == nil || hit.confidence > bestCandidate!.confidence {
                    bestCandidate = hit
                }
            case .rateLimited:
                return bestCandidate.map { .matched($0) } ?? .rateLimited
            case .noMatch:
                break
            }
        }

        return bestCandidate.map { .matched($0) } ?? .noMatch
    }

    /// Resolves a user-supplied `owner/repo` or GitHub URL into a ready-to-link candidate.
    public func resolveManualRepo(
        input: String,
        slug: String,
        skillDir: String,
        otherUnlinkedSlugs: [String] = []
    ) async throws -> GitHubRepoCandidate {
        guard let parsed = SkillsShClient.parseGitHubInput(input) else {
            throw GitHubMatchError.invalidRepositoryInput(input)
        }
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localSkillMdPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        guard let localText = try? String(contentsOfFile: localSkillMdPath, encoding: .utf8) else {
            throw GitHubMatchError.localSkillMarkdownMissing(localSkillMdPath)
        }

        let snapshot = try await client.fetchRepoTreeCached(repo: parsed.repo)
        guard let skillPath = Self.locateBestSkillPath(
            in: snapshot.blobPaths,
            slug: slug,
            preferredSubpath: parsed.subpath
        ) else {
            throw GitHubMatchError.skillMarkdownNotFoundInRepo(repo: parsed.repo)
        }

        let remoteText = (try? await fetchRemoteSkillMarkdown(repo: parsed.repo, path: skillPath)) ?? ""
        let similarity = Self.computeContentSimilarity(localText: localText, remoteText: remoteText)
        let folder = Self.folderPath(for: skillPath)
        let fullFolderExact = similarity.exactMatch
            && Self.folderMatchesRemoteTree(localDir: resolvedDir, remoteFolder: folder, snapshot: snapshot)
        let treeHash = folder.isEmpty ? snapshot.treeHashes["__ROOT__"] : snapshot.treeHashes[folder]
        let siblings = Self.findSiblingMatches(
            in: snapshot,
            excludingSlug: slug,
            otherUnlinkedSlugs: otherUnlinkedSlugs
        )

        return GitHubRepoCandidate(
            repo: parsed.repo,
            skillPath: skillPath,
            treeHash: treeHash,
            confidence: fullFolderExact ? 100 : Self.confidenceScore(similarity: similarity, method: .manual, slugMatchesFolder: true),
            exactMatch: fullFolderExact,
            method: .manual,
            stars: nil,
            installs: nil,
            reason: fullFolderExact ? "Exact folder match" : "Manually linked GitHub repo",
            siblings: siblings
        )
    }

    // MARK: - Local Signal Extraction (Zero Network)

    struct LocalSignal: Sendable, Hashable {
        var repo: String
        var method: GitHubMatchMethod
        var preferredSubpath: String?
    }

    func detectLocalSignals(
        slug: String,
        candidateDirs: [String],
        localSkillText: String
    ) -> [LocalSignal] {
        var results: [LocalSignal] = []
        var seen = Set<String>()

        func appendUnique(_ repo: String, method: GitHubMatchMethod, subpath: String? = nil) {
            let key = repo.lowercased()
            guard !seen.contains(key) else { return }
            seen.insert(key)
            results.append(LocalSignal(repo: repo, method: method, preferredSubpath: subpath))
        }

        let homeStd = (store.userHome as NSString).standardizingPath

        // 1. Walk up each variant directory looking for `.git/config`
        for dir in candidateDirs {
            let resolved = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
            var current = resolved
            for _ in 0..<6 {
                if current == homeStd || current == "/" { break }
                let gitConfig = (current as NSString).appendingPathComponent(".git/config")
                if let repo = Self.parseOriginRepo(fromGitConfigAt: gitConfig) {
                    let rel = resolved.hasPrefix(current + "/")
                        ? String(resolved.dropFirst(current.count + 1))
                        : nil
                    appendUnique(repo, method: .gitRemote, subpath: rel)
                    break
                }
                let parent = (current as NSString).deletingLastPathComponent
                if parent == current { break }
                current = parent
            }
        }

        // 2. Claude Code plugin marketplaces (`known_marketplaces.json`, `cache/<mp>/...`, `marketplaces/<mp>/.git/config`)
        let claudeMarketplaces = loadClaudeKnownMarketplaces()
        for dir in candidateDirs {
            let paths = [dir, URL(fileURLWithPath: dir).resolvingSymlinksInPath().path]
            for path in paths {
                if let range = path.range(of: "/.claude/plugins/cache/") {
                    let after = String(path[range.upperBound...])
                    if let mpName = after.split(separator: "/").first.map(String.init),
                       let repo = claudeMarketplaces[mpName] {
                        appendUnique(repo, method: .claudeMarketplace)
                    }
                }
            }
        }
        for (mpName, repo) in claudeMarketplaces {
            if let subpath = findSkillInClaudeMarketplace(marketplaceName: mpName, slug: slug) {
                appendUnique(repo, method: .claudeMarketplace, subpath: subpath)
            }
        }

        // 3. Frontmatter & sibling plugin.json GitHub URLs
        for repo in Self.extractGitHubRepos(fromFrontmatterOf: localSkillText) {
            appendUnique(repo, method: .frontmatter)
        }
        for dir in candidateDirs {
            let resolved = URL(fileURLWithPath: dir).resolvingSymlinksInPath().path
            let parent1 = (resolved as NSString).deletingLastPathComponent
            let parent2 = (parent1 as NSString).deletingLastPathComponent
            let parent3 = (parent2 as NSString).deletingLastPathComponent
            let manifestCandidates = [
                (resolved as NSString).appendingPathComponent("plugin.json"),
                (parent1 as NSString).appendingPathComponent("plugin.json"),
                (parent2 as NSString).appendingPathComponent("plugin.json"),
                (parent2 as NSString).appendingPathComponent("gemini-extension.json"),
                (parent1 as NSString).appendingPathComponent(".claude-plugin/plugin.json"),
                (parent2 as NSString).appendingPathComponent(".claude-plugin/plugin.json"),
                (parent3 as NSString).appendingPathComponent(".claude-plugin/plugin.json")
            ]
            for mf in manifestCandidates {
                guard let txt = try? String(contentsOfFile: mf, encoding: .utf8) else { continue }
                for repo in Self.extractGitHubRepos(fromText: txt) {
                    appendUnique(repo, method: .frontmatter)
                }
            }
        }

        return results
    }

    static func isNonUpstreamMirrorOrLeakRepo(_ repo: String) -> Bool {
        let lower = repo.lowercased()
        let blockedTokens = [
            "system_prompts_leaks",
            "system-prompts-leaks",
            "prompt-leaks",
            "prompt_leaks",
            "leaked-prompts",
            "leaked_prompts"
        ]
        return blockedTokens.contains { lower.contains($0) }
    }

    /// Returns `true` when a skill path belongs to a harness's built-in/bundled system skills
    /// (which ship with the app and should never be linked to external GitHub repos).
    public static func isBuiltInHarnessSkill(realPath: String, storeKey: String) -> Bool {
        let lowerPath = realPath.lowercased()
        let lowerKey = storeKey.lowercased()
        return lowerKey.contains("builtin")
            || lowerKey.contains("system")
            || lowerPath.contains("/builtin/skills/")
            || lowerPath.contains("/.system/")
            || lowerPath.contains("/.cursor/skills-cursor/")
            || lowerPath.contains("/skills-cursor/")
    }

    private func loadClaudeKnownMarketplaces() -> [String: String] {
        let fm = FileManager.default
        let pluginsRoot = (store.userHome as NSString).appendingPathComponent(".claude/plugins")
        let knownPath = (pluginsRoot as NSString).appendingPathComponent("known_marketplaces.json")
        var map: [String: String] = [:]

        if let data = try? Data(contentsOf: URL(fileURLWithPath: knownPath)),
           let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for (name, val) in raw {
                guard let dict = val as? [String: Any],
                      let source = dict["source"] as? [String: Any]
                else { continue }
                let rawRepo = (source["repo"] as? String) ?? (source["url"] as? String)
                if let rawRepo, let normalized = SkillsShClient.normalizeGitHubRepoSlug(rawRepo) {
                    map[name] = normalized
                }
            }
        }

        let mpRoot = (pluginsRoot as NSString).appendingPathComponent("marketplaces")
        if let entries = try? fm.contentsOfDirectory(atPath: mpRoot) {
            for name in entries where map[name] == nil {
                let gitConfig = ((mpRoot as NSString).appendingPathComponent(name) as NSString)
                    .appendingPathComponent(".git/config")
                if let repo = Self.parseOriginRepo(fromGitConfigAt: gitConfig) {
                    map[name] = repo
                }
            }
        }
        return map
    }

    private func findSkillInClaudeMarketplace(marketplaceName: String, slug: String) -> String? {
        let fm = FileManager.default
        let mpDir = ((store.userHome as NSString)
            .appendingPathComponent(".claude/plugins/marketplaces") as NSString)
            .appendingPathComponent(marketplaceName)
        guard fm.fileExists(atPath: mpDir) else { return nil }

        // Fast common path checks first before falling back to bounded enumeration
        let directCandidates = [
            "skills/\(slug)/SKILL.md",
            "\(slug)/skills/\(slug)/SKILL.md",
            "plugins/\(slug)/skills/\(slug)/SKILL.md",
            ".claude/skills/\(slug)/SKILL.md",
            "\(slug)/SKILL.md"
        ]
        for rel in directCandidates {
            let full = (mpDir as NSString).appendingPathComponent(rel)
            if fm.fileExists(atPath: full) {
                return rel
            }
        }

        guard let enumerator = fm.enumerator(atPath: mpDir) else { return nil }
        let lowerSlug = slug.lowercased()
        while let rel = enumerator.nextObject() as? String {
            if rel.hasPrefix(".git/") || rel.contains("/node_modules/") {
                enumerator.skipDescendants()
                continue
            }
            if rel.hasSuffix("/SKILL.md") {
                let parentName = ((rel as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased()
                if parentName == lowerSlug {
                    return rel
                }
            }
        }
        return nil
    }

    static func parseOriginRepo(fromGitConfigAt path: String) -> String? {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        let lines = content.components(separatedBy: .newlines)
        var inOrigin = false
        var fallbackUrl: String?
        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                inOrigin = line.lowercased() == "[remote \"origin\"]"
                continue
            }
            if line.lowercased().hasPrefix("url") && line.contains("=") {
                let value = line.split(separator: "=", maxSplits: 1).last?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                if let repo = SkillsShClient.normalizeGitHubRepoSlug(value) {
                    if inOrigin { return repo }
                    if fallbackUrl == nil { fallbackUrl = repo }
                }
            }
        }
        return fallbackUrl
    }

    static func extractGitHubRepos(fromFrontmatterOf text: String) -> [String] {
        guard text.hasPrefix("---\n") || text.hasPrefix("---\r\n") else { return [] }
        let lines = text.components(separatedBy: .newlines)
        var fmLines: [String] = []
        for idx in 1..<lines.count {
            if lines[idx].trimmingCharacters(in: .whitespaces) == "---" { break }
            fmLines.append(lines[idx])
        }
        return extractGitHubRepos(fromText: fmLines.joined(separator: "\n"))
    }

    static func extractGitHubRepos(fromText text: String) -> [String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"https?://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)"#,
            options: []
        ) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        var seen = Set<String>()
        var repos: [String] = []
        for match in regex.matches(in: text, options: [], range: range) {
            guard match.numberOfRanges >= 2,
                  let subRange = Range(match.range(at: 1), in: text)
            else { continue }
            let raw = String(text[subRange])
            if let normalized = SkillsShClient.normalizeGitHubRepoSlug(raw) {
                let key = normalized.lowercased()
                if !seen.contains(key) {
                    seen.insert(key)
                    repos.append(normalized)
                }
            }
        }
        return repos
    }

    // MARK: - Tree Path Priority & Sibling Discovery

    /// Chooses the canonical `SKILL.md` path for `slug` within a repository's blob paths,
    /// preferring `skills/<slug>/SKILL.md` over hidden tool mirrors like `.cursor/skills/<slug>/SKILL.md`.
    static func locateBestSkillPath(
        in blobPaths: [String],
        slug: String,
        preferredSubpath: String? = nil
    ) -> String? {
        let skillMdPaths = blobPaths.filter { $0 == "SKILL.md" || $0.hasSuffix("/SKILL.md") }
        guard !skillMdPaths.isEmpty else { return nil }

        if let preferredSubpath, !preferredSubpath.isEmpty {
            let trimmed = preferredSubpath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let exactMd = trimmed.hasSuffix("/SKILL.md") || trimmed == "SKILL.md"
                ? trimmed
                : "\(trimmed)/SKILL.md"
            if let hit = skillMdPaths.first(where: { $0.caseInsensitiveCompare(exactMd) == .orderedSame }) {
                return hit
            }
        }

        let lowerSlug = slug.lowercased()
        let matchingFolderPaths = skillMdPaths.filter { path in
            guard path != "SKILL.md" else { return false }
            let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased()
            return parent == lowerSlug
        }

        if !matchingFolderPaths.isEmpty {
            return matchingFolderPaths.min { lhs, rhs in
                pathPriority(lhs) < pathPriority(rhs)
            }
        }

        if skillMdPaths.contains("SKILL.md") {
            return "SKILL.md"
        }

        if skillMdPaths.count == 1 {
            return skillMdPaths[0]
        }

        return nil
    }

    private static func pathPriority(_ path: String) -> (Int, Int, String) {
        let components = path.split(separator: "/").map(String.init)
        let hasHiddenComponent = components.contains { $0.hasPrefix(".") && $0 != ".curated" }
        let lower = path.lowercased()

        let rank: Int
        if lower.hasPrefix("skills/") && !hasHiddenComponent {
            rank = 0
        } else if !hasHiddenComponent && components.contains(where: { $0.lowercased() == "skills" }) {
            rank = 1
        } else if !hasHiddenComponent {
            rank = 2
        } else {
            rank = 3
        }
        return (rank, components.count, lower)
    }

    static func findSiblingMatches(
        in snapshot: SkillsShClient.RepoTreeSnapshot,
        excludingSlug: String,
        otherUnlinkedSlugs: [String]
    ) -> [GitHubSiblingMatch] {
        guard !otherUnlinkedSlugs.isEmpty else { return [] }
        let excludedLower = excludingSlug.lowercased()
        var matches: [GitHubSiblingMatch] = []
        var seen = Set<String>()

        for other in otherUnlinkedSlugs {
            let lower = other.lowercased()
            guard lower != excludedLower, !seen.contains(lower) else { continue }
            // Only match siblings that have an explicit folder named `<other>/SKILL.md` (not fallback root SKILL.md)
            let skillMdPaths = snapshot.blobPaths.filter { path in
                guard path.hasSuffix("/SKILL.md") else { return false }
                let parent = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased()
                return parent == lower
            }
            guard let bestPath = skillMdPaths.min(by: { pathPriority($0) < pathPriority($1) }) else {
                continue
            }
            seen.insert(lower)
            let folder = folderPath(for: bestPath)
            let hash = folder.isEmpty ? snapshot.treeHashes["__ROOT__"] : snapshot.treeHashes[folder]
            matches.append(GitHubSiblingMatch(slug: other, skillPath: bestPath, treeHash: hash))
        }

        return matches.sorted { $0.slug.localizedCaseInsensitiveCompare($1.slug) == .orderedAscending }
    }

    static func folderPath(for skillPath: String) -> String {
        let trimmed = skillPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmed == "SKILL.md" || trimmed.isEmpty { return "" }
        let dir = (trimmed as NSString).deletingLastPathComponent
        return dir == "." ? "" : dir
    }

    /// Verifies that the local skill directory has the exact same set of files and contents as the remote
    /// skill folder in `snapshot` (comparing relative paths and Git blob SHA-1s with zero extra network calls).
    static func folderMatchesRemoteTree(
        localDir: String,
        remoteFolder: String,
        snapshot: SkillsShClient.RepoTreeSnapshot
    ) -> Bool {
        let trimmedFolder = remoteFolder.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let isRepoRoot = trimmedFolder.isEmpty
        let prefix = isRepoRoot ? "" : "\(trimmedFolder)/"

        var remoteFiles: [String: String] = [:]
        for path in snapshot.blobPaths {
            let rel: String
            if isRepoRoot {
                rel = path
            } else {
                guard path.hasPrefix(prefix) else { continue }
                rel = String(path.dropFirst(prefix.count))
            }
            guard !rel.isEmpty, !shouldIgnoreRelativePath(rel, isRepoRoot: isRepoRoot) else { continue }
            remoteFiles[rel] = snapshot.blobHashes[path] ?? ""
        }
        guard !remoteFiles.isEmpty else { return false }

        let fm = FileManager.default
        let basePath = URL(fileURLWithPath: localDir).resolvingSymlinksInPath().path
        guard let enumerator = fm.enumerator(atPath: basePath) else { return false }

        var localFiles: [String: URL] = [:]
        while let rel = enumerator.nextObject() as? String {
            if shouldIgnoreRelativePath(rel, isRepoRoot: isRepoRoot) {
                enumerator.skipDescendants()
                continue
            }
            let fullUrl = URL(fileURLWithPath: (basePath as NSString).appendingPathComponent(rel)).resolvingSymlinksInPath()
            if (try? fullUrl.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                localFiles[rel] = fullUrl
            }
        }

        guard Set(localFiles.keys) == Set(remoteFiles.keys) else {
            return false
        }

        for (rel, localUrl) in localFiles {
            guard let remoteSha = remoteFiles[rel], isFullGitSha1(remoteSha) else {
                continue
            }
            guard let data = try? Data(contentsOf: localUrl),
                  gitBlobSha1Hex(for: data) == remoteSha.lowercased()
            else {
                return false
            }
        }

        return true
    }

    private static let skillFolderIgnoredNames: Set<String> = [
        ".ds_store", ".git", ".github", ".gitlab", ".env", ".venv", "venv",
        "node_modules", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"
    ]

    private static let repoRootMetadataFiles: Set<String> = [
        "readme.md", "readme", "license", "license.md", "license.txt",
        "changelog.md", "contributing.md", "code_of_conduct.md", "security.md",
        ".gitignore", ".gitattributes", ".editorconfig", ".npmignore",
        "package.json", "package-lock.json", "pnpm-lock.yaml", "yarn.lock", "bun.lock"
    ]

    private static func shouldIgnoreRelativePath(_ rel: String, isRepoRoot: Bool) -> Bool {
        let components = rel.split(separator: "/").map(String.init)
        for comp in components {
            if skillFolderIgnoredNames.contains(comp.lowercased()) {
                return true
            }
        }
        if isRepoRoot, let first = components.first {
            let lowerFirst = first.lowercased()
            // Ignore hidden repo-root folders (.github, .cursor, .claude-plugin, .vscode, etc.)
            // and standard repository docs/manifests that skill installers do not copy into skill folders.
            if first.hasPrefix(".") {
                return true
            }
            if components.count == 1 && repoRootMetadataFiles.contains(lowerFirst) {
                return true
            }
        }
        return false
    }

    private static func isFullGitSha1(_ sha: String) -> Bool {
        sha.count == 40 && sha.unicodeScalars.allSatisfy {
            ($0.value >= 48 && $0.value <= 57) || ($0.value >= 97 && $0.value <= 102) || ($0.value >= 65 && $0.value <= 70)
        }
    }

    static func gitBlobSha1Hex(for data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Checks whether the local skill folder at `skillDir` matches the remote folder at `repo`/`skillPath`
    /// (both `SKILL.md` and every sibling file in the folder).
    public func isExactRemoteMatch(repo: String, skillPath: String, skillDir: String) async -> Bool {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        guard let localText = try? String(contentsOfFile: localPath, encoding: .utf8),
              let remoteText = try? await fetchRemoteSkillMarkdown(repo: repo, path: skillPath),
              Self.computeContentSimilarity(localText: localText, remoteText: remoteText).exactMatch,
              let snapshot = try? await client.fetchRepoTreeCached(repo: repo)
        else { return false }
        let folder = Self.folderPath(for: skillPath)
        return Self.folderMatchesRemoteTree(localDir: resolvedDir, remoteFolder: folder, snapshot: snapshot)
    }

    /// Content-verifies a sibling local skill against an already-known GitHub repository & path.
    public func verifyCandidate(
        repo: String,
        skillPath: String,
        treeHash: String?,
        slug: String,
        skillDir: String,
        method: GitHubMatchMethod = .skillsShContent
    ) async -> GitHubRepoCandidate? {
        let resolvedDir = PathUtils.expandTilde(skillDir, home: store.userHome)
        let localPath = (resolvedDir as NSString).appendingPathComponent("SKILL.md")
        guard let localText = try? String(contentsOfFile: localPath, encoding: .utf8),
              let remoteText = try? await fetchRemoteSkillMarkdown(repo: repo, path: skillPath)
        else { return nil }

        let similarity = Self.computeContentSimilarity(localText: localText, remoteText: remoteText)
        guard similarity.passesMatchGate else { return nil }

        let folder = Self.folderPath(for: skillPath)
        let folderName = folder.isEmpty ? "" : (folder as NSString).lastPathComponent.lowercased()
        let fullFolderExact: Bool
        if similarity.exactMatch, let snapshot = try? await client.fetchRepoTreeCached(repo: repo) {
            fullFolderExact = Self.folderMatchesRemoteTree(localDir: resolvedDir, remoteFolder: folder, snapshot: snapshot)
        } else {
            fullFolderExact = false
        }
        let confidence = Self.confidenceScore(
            similarity: similarity,
            method: method,
            slugMatchesFolder: folderName == slug.lowercased()
        )
        return GitHubRepoCandidate(
            repo: repo,
            skillPath: skillPath,
            treeHash: treeHash,
            confidence: confidence,
            exactMatch: fullFolderExact,
            method: method,
            stars: nil,
            installs: nil,
            reason: Self.formatMatchReason(exactMatch: fullFolderExact, method: method, stars: nil, installs: nil),
            siblings: []
        )
    }

    // MARK: - Persistent Match Cache

    public struct MatchCacheEntry: Codable, Sendable, Hashable {
        public var contentHash: String
        public var checkedAt: Date
        public var candidate: GitHubRepoCandidate?

        public init(contentHash: String, checkedAt: Date = Date(), candidate: GitHubRepoCandidate? = nil) {
            self.contentHash = contentHash
            self.checkedAt = checkedAt
            self.candidate = candidate
        }
    }

    public var matchCachePath: String {
        (store.shelfHome as NSString).appendingPathComponent("github-matches-cache-v3.json")
    }

    public func loadMatchCache() -> [String: MatchCacheEntry] {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: matchCachePath)),
              let decoded = try? JSONDecoder().decode([String: MatchCacheEntry].self, from: data)
        else { return [:] }
        return decoded
    }

    public func saveMatchCache(_ cache: [String: MatchCacheEntry]) {
        try? FileManager.default.createDirectory(atPath: store.shelfHome, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(cache) {
            try? ZipArchiveWriter.writeDataAtomically(data, to: matchCachePath)
        }
    }

    // MARK: - Remote Fetches

    private func fetchRemoteSkillMarkdown(repo: String, path: String) async throws -> String? {
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let encodedPath = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://raw.githubusercontent.com/\(repo)/HEAD/\(encodedPath)")
        else { return nil }
        let data = try await client.githubGet(url: url, acceptRaw: true)
        return String(data: data, encoding: .utf8)
    }

    private struct GitHubRepoSearchItem: Sendable {
        var fullName: String
        var stars: Int
    }

    private func searchGitHubRepositories(slug: String, limit: Int) async throws -> [GitHubRepoSearchItem] {
        var components = URLComponents(string: "https://api.github.com/search/repositories")
        components?.queryItems = [
            URLQueryItem(name: "q", value: "\(slug) in:name"),
            URLQueryItem(name: "sort", value: "stars"),
            URLQueryItem(name: "per_page", value: "\(max(1, min(limit, 8)))")
        ]
        guard let url = components?.url else { return [] }
        let data = try await client.githubGet(url: url)

        struct SearchResp: Decodable {
            struct Item: Decodable {
                var full_name: String
                var stargazers_count: Int?
            }
            var items: [Item]
        }
        guard let decoded = try? JSONDecoder().decode(SearchResp.self, from: data) else { return [] }
        return decoded.items.compactMap { item in
            guard let normalized = SkillsShClient.normalizeGitHubRepoSlug(item.full_name) else { return nil }
            return GitHubRepoSearchItem(fullName: normalized, stars: item.stargazers_count ?? 0)
        }
    }

    // MARK: - Display Copy

    private static func formatMatchReason(
        exactMatch: Bool,
        method: GitHubMatchMethod,
        stars: Int?,
        installs: Int?
    ) -> String {
        var parts: [String] = []
        if exactMatch {
            parts.append("Exact SKILL.md match")
        } else {
            parts.append("Matches SKILL.md · Newer on GitHub")
        }

        switch method {
        case .gitRemote:
            parts.append("git origin")
        case .claudeMarketplace:
            parts.append("Claude plugin")
        case .frontmatter:
            parts.append("metadata link")
        case .skillsShContent:
            if let stars, stars > 0 {
                parts.append("\(formatCompactCount(stars)) ★")
            } else if let installs, installs > 0 {
                parts.append("\(formatCompactCount(installs)) installs")
            }
        case .githubSearchContent:
            if let stars, stars > 0 {
                parts.append("\(formatCompactCount(stars)) ★")
            }
        case .manual:
            break
        }

        return parts.joined(separator: " · ")
    }

    private static func formatCompactCount(_ n: Int) -> String {
        if n >= 1_000_000 {
            return String(format: "%.1fM", Double(n) / 1_000_000.0)
        } else if n >= 1_000 {
            return String(format: "%.1fk", Double(n) / 1_000.0)
        }
        return "\(n)"
    }
}
