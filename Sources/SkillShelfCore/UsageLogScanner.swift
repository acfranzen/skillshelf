import Foundation
import Darwin

public struct UsageIndexProgress: Sendable, Hashable {
    public var scannedFiles: Int
    public var totalFiles: Int
    public var dirtyFilesProcessed: Int
    public var newInvocationsFound: Int
    public var currentHarness: String?

    public init(
        scannedFiles: Int,
        totalFiles: Int,
        dirtyFilesProcessed: Int,
        newInvocationsFound: Int,
        currentHarness: String? = nil
    ) {
        self.scannedFiles = scannedFiles
        self.totalFiles = totalFiles
        self.dirtyFilesProcessed = dirtyFilesProcessed
        self.newInvocationsFound = newInvocationsFound
        self.currentHarness = currentHarness
    }

    public var fractionCompleted: Double {
        guard totalFiles > 0 else { return 1.0 }
        return min(1.0, max(0.0, Double(scannedFiles) / Double(totalFiles)))
    }
}

public struct UsageIndexReport: Codable, Sendable, Hashable {
    public var totalFilesDiscovered: Int
    public var filesScanned: Int
    public var filesSkippedUnchanged: Int
    public var newInvocationsRecorded: Int
    public var durationMs: Int
    public var status: UsageIndexStatus

    public init(
        totalFilesDiscovered: Int,
        filesScanned: Int,
        filesSkippedUnchanged: Int,
        newInvocationsRecorded: Int,
        durationMs: Int,
        status: UsageIndexStatus
    ) {
        self.totalFilesDiscovered = totalFilesDiscovered
        self.filesScanned = filesScanned
        self.filesSkippedUnchanged = filesSkippedUnchanged
        self.newInvocationsRecorded = newInvocationsRecorded
        self.durationMs = durationMs
        self.status = status
    }
}

public struct UsageLogSource: Sendable, Hashable {
    public var harness: String
    public var filePath: String
    public var mtimeNs: Int64
    public var fileSize: Int64
    public var inode: UInt64

    public init(harness: String, filePath: String, mtimeNs: Int64, fileSize: Int64, inode: UInt64) {
        self.harness = harness
        self.filePath = filePath
        self.mtimeNs = mtimeNs
        self.fileSize = fileSize
        self.inode = inode
    }
}

public struct SkillNameResolver: Sendable {
    private let knownSlugs: Set<String>
    private let pathToSlug: [String: String]
    private let suffixToSlug: [String: String]
    private let userHome: String

    public init(skills: [Skill] = [], userHome: String) {
        self.userHome = userHome
        var slugs = Set<String>()
        var pathMap: [String: String] = [:]
        var suffixCounts: [String: [String]] = [:]

        for skill in skills {
            let slug = skill.slug.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !slug.isEmpty else { continue }
            slugs.insert(slug)

            let expandedReal = PathUtils.expandTilde(skill.realPath, home: userHome)
            let normalizedReal = URL(fileURLWithPath: expandedReal).standardizedFileURL.path
            pathMap[normalizedReal.lowercased()] = slug

            for entry in skill.apps {
                let expandedApp = PathUtils.expandTilde(entry.path, home: userHome)
                let normalizedApp = URL(fileURLWithPath: expandedApp).standardizedFileURL.path
                pathMap[normalizedApp.lowercased()] = slug
            }

            // Support resolving namespaced skills like "acfranzen--bro" -> "bro" only when unambiguous
            if let range = slug.range(of: "--", options: .backwards) {
                let tail = String(slug[range.upperBound...])
                if !tail.isEmpty {
                    suffixCounts[tail, default: []].append(slug)
                }
            }
        }

        var uniqueSuffixes: [String: String] = [:]
        for (tail, matches) in suffixCounts where matches.count == 1 && !slugs.contains(tail) {
            uniqueSuffixes[tail] = matches[0]
        }

        self.knownSlugs = slugs
        self.pathToSlug = pathMap
        self.suffixToSlug = uniqueSuffixes
    }

    public func isKnownSkill(_ slug: String) -> Bool {
        knownSlugs.contains(slug.lowercased())
    }

    /// Resolves a raw skill name (e.g. "/bro", "$bro", "skillemetry:onboarding", "bro") into a canonical slug.
    public func resolveRawName(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        while cleaned.hasPrefix("/") || cleaned.hasPrefix("$") {
            cleaned.removeFirst()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 128 else { return nil }
        guard !cleaned.contains(where: { $0.isWhitespace || $0.isNewline }) else { return nil }

        let lower = cleaned.lowercased()
        if knownSlugs.contains(lower) {
            return lower
        }

        // Handle plugin-scoped names like "skillemetry:onboarding" or "superpowers:brainstorming"
        if let colonIdx = lower.lastIndex(of: ":") {
            let tail = String(lower[lower.index(after: colonIdx)...])
            if !tail.isEmpty {
                if knownSlugs.contains(tail) { return tail }
                if let mapped = suffixToSlug[tail] { return mapped }
                return tail
            }
        }

        if let mapped = suffixToSlug[lower] {
            return mapped
        }

        return lower
    }

    /// Resolves a file path ending in `/SKILL.md` into a canonical skill slug.
    /// Returns `nil` if the path is not a recognized `SKILL.md` path.
    public func resolveSkillFilePath(_ rawPath: String) -> String? {
        var cleaned = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        // Antigravity transcript tool_calls sometimes wrap string values in literal quotes: "\"/Users/.../SKILL.md\""
        while (cleaned.hasPrefix("\"") && cleaned.hasSuffix("\"")) || (cleaned.hasPrefix("'") && cleaned.hasSuffix("'")) {
            guard cleaned.count >= 2 else { break }
            cleaned = String(cleaned.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !cleaned.isEmpty else { return nil }

        let expanded = PathUtils.expandTilde(cleaned, home: userHome)
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard url.lastPathComponent.lowercased() == "skill.md" else { return nil }

        let dirPath = url.deletingLastPathComponent().path
        let lowerDir = dirPath.lowercased()

        // 1. Direct match against scanned SkillShelf skill paths
        if let direct = pathToSlug[lowerDir] {
            return direct
        }

        // 2. Follow symlinks if file exists on disk
        if FileManager.default.fileExists(atPath: dirPath) {
            let realDir = ShelfStore.resolveRealPath(dirPath).lowercased()
            if let mapped = pathToSlug[realDir] {
                return mapped
            }
        }

        // 3. Fallback: require the SKILL.md to sit inside a recognized skills folder hierarchy
        guard Self.isRecognizedSkillsDirectory(lowerDir) else {
            return nil
        }

        let folderName = (dirPath as NSString).lastPathComponent
        return resolveRawName(folderName)
    }

    private static func isRecognizedSkillsDirectory(_ lowerDirPath: String) -> Bool {
        let markers = [
            "/.agents/skills/",
            "/.config/agents/skills/",
            "/.claude/skills/",
            "/.claude/plugins/",
            "/.codex/skills/",
            "/.codex/plugins/",
            "/.codex/superpowers/",
            "/.cursor/skills/",
            "/.cursor/skills-cursor/",
            "/.cursor/plugins/",
            "/.gemini/skills/",
            "/.gemini/config/skills/",
            "/.gemini/config/plugins/",
            "/.gemini/plugins/",
            "/.gemini/antigravity/",
            "/.grok/skills/",
            "/.kiro/skills/",
            "/.openclaw/skills/",
            "/.config/muse/skills/",
            "/.muse/skills/",
            "/.copilot/skills/",
            "/.config/opencode/skills/",
            "/claude/local-agent-mode-sessions/",
            "/skills/"
        ]
        return markers.contains { lowerDirPath.contains($0) }
    }
}

public struct UsageLogScanner: Sendable {
    public static let parserVersion = 1

    public let shelfStore: ShelfStore
    public let usageStore: UsageStore

    public init(shelfStore: ShelfStore = ShelfStore(), usageStore: UsageStore? = nil) {
        self.shelfStore = shelfStore
        self.usageStore = usageStore ?? UsageStore(store: shelfStore)
    }

    /// Built-in Claude Code CLI slash commands that are NOT skills (skipped unless explicitly installed as a skill).
    public static let builtInClaudeCommands: Set<String> = [
        "add-dir", "agents", "bashes", "btw", "bug", "chrome", "clear", "color", "compact",
        "config", "context", "copy", "cost", "desktop", "doctor", "effort", "exit", "export",
        "extra-usage", "fast", "feedback", "help", "hooks", "ide", "init", "insights",
        "install-github-app", "keybindings", "login", "logout", "loop", "mcp", "memory",
        "mobile", "model", "output-style", "passes", "permissions", "plan", "plugin",
        "plugins", "pr-comments", "privacy-settings", "quit", "rate-limit-options", "rc",
        "release-notes", "reload-plugins", "remote-control", "rename", "resume", "review",
        "rewind", "sandbox", "schedule", "security-review", "skills", "stats", "status",
        "statusline", "stickers", "tasks", "terminal-setup", "theme", "todos", "upgrade",
        "usage", "vim", "voice"
    ]

    public func indexAll(
        skills: [Skill] = [],
        harnesses: Set<String>? = nil,
        reindex: Bool = false,
        onProgress: (@Sendable (UsageIndexProgress) -> Void)? = nil
    ) async throws -> UsageIndexReport {
        let start = ContinuousClock.now
        try usageStore.ensureSchema()
        if reindex {
            try usageStore.resetAll()
        }

        let resolver = SkillNameResolver(skills: skills, userHome: shelfStore.userHome)
        let existingCursors = reindex ? [:] : (try usageStore.loadAllCursors())
        let discovered = discoverLogSources(harnesses: harnesses)
            .sorted { $0.mtimeNs > $1.mtimeNs } // newest first so recent counts appear immediately

        if !reindex && !existingCursors.isEmpty {
            let discoveredPaths = Set(discovered.map(\.filePath))
            let stalePaths = existingCursors.values.compactMap { cursor -> String? in
                guard !discoveredPaths.contains(cursor.filePath) else { return nil }
                if let harnesses {
                    let matchesClaudeAlias = cursor.harness == "claude-desktop" && harnesses.contains("claude")
                    guard harnesses.contains(cursor.harness) || matchesClaudeAlias else { return nil }
                }
                return cursor.filePath
            }
            if !stalePaths.isEmpty {
                try usageStore.deleteFiles(stalePaths)
            }
        }

        var dirtyCount = 0
        var skippedCount = 0
        var newInvocationsCount = 0
        var scannedSoFar = 0
        var pendingBatch: [(cursor: UsageScanCursor, invocations: [SkillInvocationRecord], replaceExistingForFile: Bool)] = []
        var pendingInvocationCount = 0
        var lastProgressEmit = ContinuousClock.now

        func flushBatch() throws {
            guard !pendingBatch.isEmpty else { return }
            try usageStore.commitFileBatch(pendingBatch)
            pendingBatch.removeAll(keepingCapacity: true)
            pendingInvocationCount = 0
        }

        for source in discovered {
            if Task.isCancelled {
                try flushBatch()
                break
            }

            scannedSoFar += 1
            let prior = existingCursors[source.filePath]
            if let prior,
               prior.parserVersion == Self.parserVersion,
               prior.inode == source.inode,
               prior.fileSize == source.fileSize,
               prior.mtimeNs == source.mtimeNs
            {
                skippedCount += 1
            } else {
                let isIncremental = prior != nil
                    && prior!.parserVersion == Self.parserVersion
                    && prior!.inode == source.inode
                    && source.fileSize >= prior!.byteOffset
                let startOffset: Int64 = isIncremental ? prior!.byteOffset : 0
                let replaceExisting = prior != nil && !isIncremental

                if let scanOutput = Self.scanFile(
                    source: source,
                    startOffset: startOffset,
                    resolver: resolver
                ) {
                    dirtyCount += 1
                    newInvocationsCount += scanOutput.invocations.count
                    pendingInvocationCount += scanOutput.invocations.count
                    pendingBatch.append((
                        cursor: scanOutput.cursor,
                        invocations: scanOutput.invocations,
                        replaceExistingForFile: replaceExisting
                    ))
                    if pendingBatch.count >= 50 || pendingInvocationCount >= 400 {
                        try flushBatch()
                    }
                }
            }

            if let onProgress {
                let elapsed = ContinuousClock.now - lastProgressEmit
                let isMilestone = scannedSoFar == discovered.count || elapsed >= .milliseconds(250)
                if isMilestone {
                    lastProgressEmit = ContinuousClock.now
                    onProgress(
                        UsageIndexProgress(
                            scannedFiles: scannedSoFar,
                            totalFiles: discovered.count,
                            dirtyFilesProcessed: dirtyCount,
                            newInvocationsFound: newInvocationsCount,
                            currentHarness: source.harness
                        )
                    )
                }
            }
        }

        try flushBatch()
        try usageStore.setLastIndexedAt(UsageDateFormat.isoString(from: Date()))

        let elapsed = ContinuousClock.now - start
        let durationMs = Int(Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0)
            + Int(elapsed.components.seconds * 1000)
        let status = try usageStore.indexStatus()
        return UsageIndexReport(
            totalFilesDiscovered: discovered.count,
            filesScanned: dirtyCount,
            filesSkippedUnchanged: skippedCount,
            newInvocationsRecorded: newInvocationsCount,
            durationMs: durationMs,
            status: status
        )
    }

    // MARK: - Source Discovery

    public func discoverLogSources(harnesses: Set<String>? = nil) -> [UsageLogSource] {
        let h = shelfStore.userHome
        var results: [UsageLogSource] = []

        func want(_ key: String) -> Bool {
            harnesses == nil || harnesses!.contains(key)
        }

        if want("claude") || want("claude-desktop") {
            collectFiles(
                under: "\(h)/.claude/projects",
                harness: "claude",
                maxDepth: 6,
                matching: { _, name in
                    name.hasSuffix(".jsonl") && name != "history.jsonl"
                },
                into: &results
            )

            // Collect Claude Desktop Cowork (local-agent-mode-sessions) transcripts under the
            // unified "claude" harness, preferring `.claude/projects/*.jsonl` and only falling
            // back to `audit.jsonl` when a session folder has no `.claude/projects/*.jsonl` so
            // Cowork invocations are never double-counted.
            var coworkCandidates: [UsageLogSource] = []
            collectFiles(
                under: "\(h)/Library/Application Support/Claude/local-agent-mode-sessions",
                harness: "claude",
                maxDepth: 10,
                matching: { path, name in
                    name.hasSuffix(".jsonl") && (path.contains("/.claude/projects/") || name == "audit.jsonl")
                },
                into: &coworkCandidates
            )
            var sessionDirsWithProjects = Set<String>()
            for candidate in coworkCandidates {
                if let range = candidate.filePath.range(of: "/.claude/projects/") {
                    sessionDirsWithProjects.insert(String(candidate.filePath[..<range.lowerBound]))
                }
            }
            for candidate in coworkCandidates {
                if (candidate.filePath as NSString).lastPathComponent == "audit.jsonl" {
                    let sessionDir = (candidate.filePath as NSString).deletingLastPathComponent
                    if sessionDirsWithProjects.contains(sessionDir) {
                        continue
                    }
                }
                results.append(candidate)
            }
        }

        if want("codex") {
            collectFiles(
                under: "\(h)/.codex/sessions",
                harness: "codex",
                maxDepth: 6,
                matching: { _, name in name.hasSuffix(".jsonl") },
                into: &results
            )
            collectFiles(
                under: "\(h)/.codex/archived_sessions",
                harness: "codex",
                maxDepth: 6,
                matching: { _, name in name.hasSuffix(".jsonl") },
                into: &results
            )
        }

        if want("cursor") {
            collectFiles(
                under: "\(h)/.cursor/projects",
                harness: "cursor",
                maxDepth: 6,
                matching: { path, name in
                    name.hasSuffix(".jsonl") && path.contains("/agent-transcripts/")
                },
                into: &results
            )
        }

        if want("gemini") {
            let brainRoot = "\(h)/.gemini/antigravity/brain"
            let fm = FileManager.default
            if let convDirs = try? fm.contentsOfDirectory(atPath: brainRoot) {
                for conv in convDirs where !conv.hasPrefix(".") {
                    let transcriptPath = "\(brainRoot)/\(conv)/.system_generated/logs/transcript.jsonl"
                    if let meta = Self.statFile(transcriptPath) {
                        results.append(UsageLogSource(
                            harness: "gemini",
                            filePath: transcriptPath,
                            mtimeNs: meta.mtimeNs,
                            fileSize: meta.size,
                            inode: meta.inode
                        ))
                    }
                }
            }
        }

        if want("grok") {
            collectFiles(
                under: "\(h)/.grok/sessions",
                harness: "grok",
                maxDepth: 6,
                matching: { _, name in name == "chat_history.jsonl" || name.hasSuffix(".jsonl") },
                into: &results
            )
        }

        if want("kiro") {
            collectFiles(
                under: "\(h)/.kiro/sessions",
                harness: "kiro",
                maxDepth: 6,
                matching: { _, name in name == "messages.jsonl" || name.hasSuffix(".jsonl") },
                into: &results
            )
        }

        return results
    }

    private func collectFiles(
        under root: String,
        harness: String,
        maxDepth: Int,
        matching predicate: (String, String) -> Bool,
        into out: inout [UsageLogSource]
    ) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { return }

        func walk(_ dir: String, depth: Int) {
            guard depth <= maxDepth else { return }
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return }
            for name in names {
                if name == ".DS_Store" || name == ".git" || name == "node_modules" { continue }
                let full = (dir as NSString).appendingPathComponent(name)
                var st = stat()
                guard lstat(full, &st) == 0 else { continue }
                let mode = st.st_mode & S_IFMT
                if mode == S_IFDIR {
                    walk(full, depth: depth + 1)
                } else if mode == S_IFREG {
                    if predicate(full, name) {
                        let mtimeNs = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
                        out.append(UsageLogSource(
                            harness: harness,
                            filePath: full,
                            mtimeNs: mtimeNs,
                            fileSize: Int64(st.st_size),
                            inode: UInt64(st.st_ino)
                        ))
                    }
                }
            }
        }

        walk(root, depth: 0)
    }

    private static func statFile(_ path: String) -> (inode: UInt64, size: Int64, mtimeNs: Int64)? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let mtimeNs = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        return (UInt64(st.st_ino), Int64(st.st_size), mtimeNs)
    }

    // MARK: - Fast Byte-Offset File Scanning

    private struct FileScanOutput {
        var cursor: UsageScanCursor
        var invocations: [SkillInvocationRecord]
    }

    private static func scanFile(
        source: UsageLogSource,
        startOffset: Int64,
        resolver: SkillNameResolver
    ) -> FileScanOutput? {
        let fd = open(source.filePath, O_RDONLY)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        let actualInode = UInt64(st.st_ino)
        let actualSize = Int64(st.st_size)
        let actualMtimeNs = Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec)
        let fallbackDate = Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0)

        let effectiveStart = (startOffset > 0 && startOffset <= actualSize) ? startOffset : 0
        if effectiveStart > 0 {
            guard lseek(fd, off_t(effectiveStart), SEEK_SET) == off_t(effectiveStart) else {
                return nil
            }
        }

        let needles = prefilterNeedles(for: source.harness)
        let fileSessionHint = sessionIdHint(for: source.harness, filePath: source.filePath)
        var invocations: [SkillInvocationRecord] = []

        let chunkSize = 262_144 // 256 KB
        var readBuffer = [UInt8](repeating: 0, count: chunkSize)
        var carry = Data()
        carry.reserveCapacity(16_384)
        var carryStartOffset = effectiveStart
        var currentFileOffset = effectiveStart
        var committedEndOffset = effectiveStart

        while true {
            let bytesRead = readBuffer.withUnsafeMutableBytes { rawBuf in
                read(fd, rawBuf.baseAddress, chunkSize)
            }
            if bytesRead <= 0 { break }

            var sliceStart = 0
            for idx in 0..<bytesRead {
                if readBuffer[idx] == 0x0A { // '\n'
                    let lineEndFileOffset = currentFileOffset + Int64(idx) + 1
                    if carry.isEmpty {
                        let lineLen = idx - sliceStart
                        if lineLen > 0 {
                            readBuffer.withUnsafeBytes { rawBuf in
                                let linePtr = rawBuf.baseAddress!.advanced(by: sliceStart)
                                if Self.containsAnyNeedle(linePtr, length: lineLen, needles: needles) {
                                    let lineData = Data(bytes: linePtr, count: lineLen)
                                    Self.parseLine(
                                        lineData: lineData,
                                        lineOffset: currentFileOffset + Int64(sliceStart),
                                        harness: source.harness,
                                        sourcePath: source.filePath,
                                        sessionHint: fileSessionHint,
                                        fallbackDate: fallbackDate,
                                        resolver: resolver,
                                        into: &invocations
                                    )
                                }
                            }
                        }
                    } else {
                        if idx > sliceStart {
                            carry.append(contentsOf: readBuffer[sliceStart..<idx])
                        }
                        if !carry.isEmpty {
                            let matched = carry.withUnsafeBytes { rawBuf -> Bool in
                                guard let base = rawBuf.baseAddress else { return false }
                                return Self.containsAnyNeedle(base, length: rawBuf.count, needles: needles)
                            }
                            if matched {
                                Self.parseLine(
                                    lineData: carry,
                                    lineOffset: carryStartOffset,
                                    harness: source.harness,
                                    sourcePath: source.filePath,
                                    sessionHint: fileSessionHint,
                                    fallbackDate: fallbackDate,
                                    resolver: resolver,
                                    into: &invocations
                                )
                            }
                            carry.removeAll(keepingCapacity: true)
                        }
                    }
                    committedEndOffset = lineEndFileOffset
                    sliceStart = idx + 1
                    carryStartOffset = lineEndFileOffset
                }
            }

            if sliceStart < bytesRead {
                if carry.isEmpty {
                    carryStartOffset = currentFileOffset + Int64(sliceStart)
                }
                carry.append(contentsOf: readBuffer[sliceStart..<bytesRead])
            }
            currentFileOffset += Int64(bytesRead)
        }

        // Handle a final non-newline-terminated line if it is complete JSON (common in some logs)
        if !carry.isEmpty {
            let trimmed = carry.drop(while: { $0 == 0x20 || $0 == 0x09 || $0 == 0x0D })
            if trimmed.first == 0x7B, trimmed.last == 0x7D,
               (try? JSONSerialization.jsonObject(with: carry)) != nil
            {
                let matched = carry.withUnsafeBytes { rawBuf -> Bool in
                    guard let base = rawBuf.baseAddress else { return false }
                    return Self.containsAnyNeedle(base, length: rawBuf.count, needles: needles)
                }
                if matched {
                    Self.parseLine(
                        lineData: carry,
                        lineOffset: carryStartOffset,
                        harness: source.harness,
                        sourcePath: source.filePath,
                        sessionHint: fileSessionHint,
                        fallbackDate: fallbackDate,
                        resolver: resolver,
                        into: &invocations
                    )
                }
                committedEndOffset = currentFileOffset
            }
        }

        var seenIds = Set<String>()
        let uniqueInvocations = invocations.filter { seenIds.insert($0.id).inserted }

        let cursor = UsageScanCursor(
            filePath: source.filePath,
            harness: source.harness,
            inode: actualInode,
            byteOffset: committedEndOffset,
            fileSize: actualSize,
            mtimeNs: actualMtimeNs,
            parserVersion: Self.parserVersion,
            lastScannedAt: UsageDateFormat.isoString(from: Date())
        )
        return FileScanOutput(cursor: cursor, invocations: uniqueInvocations)
    }

    private static func prefilterNeedles(for harness: String) -> [[UInt8]] {
        switch harness {
        case "claude", "claude-desktop":
            return [
                Array("\"Skill\"".utf8),
                Array("<command-name>".utf8)
            ]
        case "codex":
            return [
                Array("<skill>".utf8)
            ]
        case "cursor":
            return [
                Array("<manually_attached_skills>".utf8),
                Array("SKILL.md".utf8),
                Array("skill.md".utf8)
            ]
        case "gemini":
            return [
                Array("SKILL.md".utf8),
                Array("skill.md".utf8)
            ]
        default:
            return [
                Array("SKILL.md".utf8),
                Array("skill.md".utf8),
                Array("<skill>".utf8)
            ]
        }
    }

    private static func containsAnyNeedle(_ haystack: UnsafeRawPointer, length: Int, needles: [[UInt8]]) -> Bool {
        for needle in needles {
            guard length >= needle.count else { continue }
            let found = needle.withUnsafeBytes { nBuf in
                memmem(haystack, length, nBuf.baseAddress, nBuf.count) != nil
            }
            if found { return true }
        }
        return false
    }

    private static func sessionIdHint(for harness: String, filePath: String) -> String? {
        if harness == "gemini" {
            // ~/.gemini/antigravity/brain/<conv-id>/.system_generated/logs/transcript.jsonl
            let components = filePath.split(separator: "/").map(String.init)
            if let brainIdx = components.firstIndex(of: "brain"), brainIdx + 1 < components.count {
                return components[brainIdx + 1]
            }
        }
        let stem = ((filePath as NSString).lastPathComponent as NSString).deletingPathExtension
        return stem.isEmpty ? nil : stem
    }

    // MARK: - Per-Harness Line Parsers

    internal static func parseLine(
        lineData: Data,
        lineOffset: Int64,
        harness: String,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        guard let obj = (try? JSONSerialization.jsonObject(with: lineData)) as? [String: Any] else {
            return
        }

        switch harness {
        case "claude", "claude-desktop":
            parseClaudeRecord(
                obj: obj,
                lineOffset: lineOffset,
                harness: harness,
                sourcePath: sourcePath,
                sessionHint: sessionHint,
                fallbackDate: fallbackDate,
                resolver: resolver,
                into: &out
            )
        case "codex":
            parseCodexRecord(
                obj: obj,
                lineOffset: lineOffset,
                sourcePath: sourcePath,
                sessionHint: sessionHint,
                fallbackDate: fallbackDate,
                resolver: resolver,
                into: &out
            )
        case "cursor":
            parseCursorRecord(
                obj: obj,
                lineOffset: lineOffset,
                sourcePath: sourcePath,
                sessionHint: sessionHint,
                fallbackDate: fallbackDate,
                resolver: resolver,
                into: &out
            )
        case "gemini":
            parseAntigravityRecord(
                obj: obj,
                lineOffset: lineOffset,
                sourcePath: sourcePath,
                sessionHint: sessionHint,
                fallbackDate: fallbackDate,
                resolver: resolver,
                into: &out
            )
        default:
            parseGenericRecord(
                obj: obj,
                lineOffset: lineOffset,
                harness: harness,
                sourcePath: sourcePath,
                sessionHint: sessionHint,
                fallbackDate: fallbackDate,
                resolver: resolver,
                into: &out
            )
        }
    }

    private static func parseClaudeRecord(
        obj: [String: Any],
        lineOffset: Int64,
        harness: String,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        guard let recType = obj["type"] as? String else { return }
        let sessionId = (obj["sessionId"] as? String) ?? sessionHint
        let uuid = obj["uuid"] as? String
        let parentUuid = obj["parentUuid"] as? String
        let cwd = obj["cwd"] as? String
        let invokedAt = UsageDateFormat.normalizeISO(obj["timestamp"] as? String, fallback: fallbackDate)
        let surface = Self.resolveClaudeSurface(entrypoint: obj["entrypoint"] as? String, sourcePath: sourcePath)

        guard let message = obj["message"] as? [String: Any] else { return }

        if recType == "assistant", let blocks = message["content"] as? [[String: Any]] {
            for (idx, block) in blocks.enumerated() {
                guard (block["type"] as? String) == "tool_use",
                      (block["name"] as? String) == "Skill",
                      let input = block["input"] as? [String: Any],
                      let rawSkill = input["skill"] as? String,
                      let slug = resolver.resolveRawName(rawSkill)
                else { continue }

                let toolUseId = block["id"] as? String
                let anchor = toolUseId ?? (uuid.map { "\($0):\(idx)" }) ?? "offset:\(lineOffset):\(idx)"
                out.append(SkillInvocationRecord(
                    id: SkillInvocationRecord.deterministicId(
                        harness: harness,
                        sessionId: sessionId,
                        eventAnchor: "skill_tool:\(anchor)",
                        skillSlug: slug
                    ),
                    skillSlug: slug,
                    rawSkillName: rawSkill,
                    harness: harness,
                    surface: surface,
                    invokedAt: invokedAt,
                    sessionId: sessionId,
                    projectPath: cwd,
                    sourcePath: sourcePath,
                    sourceOffset: lineOffset,
                    signalKind: .skillTool,
                    confidence: .high,
                    sourceEventId: toolUseId ?? uuid
                ))
            }
            return
        }

        if recType == "user" {
            let text = extractClaudeText(from: message["content"])
            guard !text.isEmpty, text.contains("<command-name>") else { return }
            for rawCmd in extractTagValues(named: "command-name", in: text) {
                guard let slug = resolver.resolveRawName(rawCmd) else { continue }
                if builtInClaudeCommands.contains(slug) && !resolver.isKnownSkill(slug) {
                    continue
                }
                // Dedup dead-end sibling records under the same parentUuid (mirrors skillemetry adapter.ts)
                let anchor = (parentUuid?.isEmpty == false ? "parent:\(parentUuid!)" : nil)
                    ?? (uuid.map { "uuid:\($0)" })
                    ?? "offset:\(lineOffset)"
                out.append(SkillInvocationRecord(
                    id: SkillInvocationRecord.deterministicId(
                        harness: harness,
                        sessionId: sessionId,
                        eventAnchor: "slash:\(anchor)",
                        skillSlug: slug
                    ),
                    skillSlug: slug,
                    rawSkillName: rawCmd,
                    harness: harness,
                    surface: surface,
                    invokedAt: invokedAt,
                    sessionId: sessionId,
                    projectPath: cwd,
                    sourcePath: sourcePath,
                    sourceOffset: lineOffset,
                    signalKind: .slashCommand,
                    confidence: .high,
                    sourceEventId: uuid
                ))
            }
        }
    }

    internal static func resolveClaudeSurface(entrypoint: String?, sourcePath: String) -> String? {
        if sourcePath.contains("/local-agent-mode-sessions/") {
            return "cowork"
        }
        guard let raw = entrypoint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty
        else { return nil }
        switch raw {
        case "claude-desktop", "claude-desktop-3p":
            return "desktop"
        case "local-agent", "local_agent":
            return "cowork"
        case "cli":
            return "cli"
        default:
            return raw
        }
    }

    private static func parseCodexRecord(
        obj: [String: Any],
        lineOffset: Int64,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        guard (obj["type"] as? String) == "response_item",
              let payload = obj["payload"] as? [String: Any],
              (payload["type"] as? String) == "message",
              (payload["role"] as? String) == "user",
              let content = payload["content"] as? [[String: Any]]
        else { return }

        let invokedAt = UsageDateFormat.normalizeISO(obj["timestamp"] as? String, fallback: fallbackDate)
        let msgId = payload["id"] as? String
        let sessionId = sessionHint

        for (blockIdx, item) in content.enumerated() {
            guard let text = item["text"] as? String, text.contains("<skill>") else { continue }
            let blocks = extractSkillTagBlocks(in: text)
            for (tagIdx, block) in blocks.enumerated() {
                let resolvedSlug: String?
                if let path = block.path, let fromPath = resolver.resolveSkillFilePath(path) {
                    resolvedSlug = fromPath
                } else if let name = block.name {
                    resolvedSlug = resolver.resolveRawName(name)
                } else {
                    resolvedSlug = nil
                }
                guard let slug = resolvedSlug else { continue }
                let rawName = block.name ?? block.path ?? slug
                let anchor = msgId.map { "\($0):\(blockIdx):\(tagIdx)" } ?? "offset:\(lineOffset):\(blockIdx):\(tagIdx)"

                out.append(SkillInvocationRecord(
                    id: SkillInvocationRecord.deterministicId(
                        harness: "codex",
                        sessionId: sessionId,
                        eventAnchor: "codex:\(anchor)",
                        skillSlug: slug
                    ),
                    skillSlug: slug,
                    rawSkillName: rawName,
                    harness: "codex",
                    invokedAt: invokedAt,
                    sessionId: sessionId,
                    projectPath: nil,
                    sourcePath: sourcePath,
                    sourceOffset: lineOffset,
                    signalKind: .codexSkillTag,
                    confidence: .high,
                    sourceEventId: msgId
                ))
            }
        }
    }

    private static func parseCursorRecord(
        obj: [String: Any],
        lineOffset: Int64,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        let role = obj["role"] as? String
        guard let message = obj["message"] as? [String: Any] else { return }
        let invokedAt = UsageDateFormat.normalizeISO(obj["timestamp"] as? String, fallback: fallbackDate)
        let sessionId = sessionHint

        if role == "user" {
            let text = extractClaudeText(from: message["content"])
            guard text.contains("<manually_attached_skills>") else { return }
            let attached = extractCursorAttachedSkills(in: text)
            for (idx, item) in attached.enumerated() {
                let slug = item.path.flatMap { resolver.resolveSkillFilePath($0) }
                    ?? resolver.resolveRawName(item.name)
                guard let slug else { continue }
                let anchor = "attached:\(lineOffset):\(idx)"
                out.append(SkillInvocationRecord(
                    id: SkillInvocationRecord.deterministicId(
                        harness: "cursor",
                        sessionId: sessionId,
                        eventAnchor: anchor,
                        skillSlug: slug
                    ),
                    skillSlug: slug,
                    rawSkillName: item.name,
                    harness: "cursor",
                    invokedAt: invokedAt,
                    sessionId: sessionId,
                    projectPath: nil,
                    sourcePath: sourcePath,
                    sourceOffset: lineOffset,
                    signalKind: .cursorAttached,
                    confidence: .high,
                    sourceEventId: nil
                ))
            }
            return
        }

        if role == "assistant", let blocks = message["content"] as? [[String: Any]] {
            for block in blocks {
                guard (block["type"] as? String) == "tool_use",
                      let toolName = block["name"] as? String,
                      toolName == "Read" || toolName == "read_file",
                      let input = block["input"] as? [String: Any]
                else { continue }

                let rawPath = (input["path"] as? String)
                    ?? (input["file_path"] as? String)
                    ?? (input["target_file"] as? String)
                guard let rawPath, let slug = resolver.resolveSkillFilePath(rawPath) else { continue }

                // Cursor transcripts have no per-message timestamps; collapse paginated reads per session
                let anchor = "read:\(sessionId ?? sourcePath)"
                out.append(SkillInvocationRecord(
                    id: SkillInvocationRecord.deterministicId(
                        harness: "cursor",
                        sessionId: sessionId,
                        eventAnchor: anchor,
                        skillSlug: slug
                    ),
                    skillSlug: slug,
                    rawSkillName: rawPath,
                    harness: "cursor",
                    invokedAt: invokedAt,
                    sessionId: sessionId,
                    projectPath: nil,
                    sourcePath: sourcePath,
                    sourceOffset: lineOffset,
                    signalKind: .skillMdRead,
                    confidence: .medium,
                    sourceEventId: block["id"] as? String
                ))
            }
        }
    }

    private static func parseAntigravityRecord(
        obj: [String: Any],
        lineOffset: Int64,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        guard (obj["type"] as? String) == "PLANNER_RESPONSE",
              let toolCalls = obj["tool_calls"] as? [[String: Any]]
        else { return }

        let createdAtRaw = obj["created_at"] as? String
        let parsedDate = createdAtRaw.flatMap { UsageDateFormat.parseISO($0) } ?? fallbackDate
        let invokedAt = UsageDateFormat.isoString(from: parsedDate)
        let bucket5Min = Int64(floor(parsedDate.timeIntervalSince1970 / 300.0))
        let stepIndex = obj["step_index"].map { "\($0)" }
        let sessionId = sessionHint

        for tc in toolCalls {
            guard let name = tc["name"] as? String,
                  name == "read_file" || name == "view_file" || name == "view_file_outline",
                  let args = tc["args"] as? [String: Any]
            else { continue }

            let rawPath = (args["Path"] as? String)
                ?? (args["AbsolutePath"] as? String)
                ?? (args["path"] as? String)
            guard let rawPath, let slug = resolver.resolveSkillFilePath(rawPath) else { continue }

            // Collapse chunked reads of the same SKILL.md within the same 5-minute window
            let anchor = "ag_read:\(bucket5Min)"
            out.append(SkillInvocationRecord(
                id: SkillInvocationRecord.deterministicId(
                    harness: "gemini",
                    sessionId: sessionId,
                    eventAnchor: anchor,
                    skillSlug: slug
                ),
                skillSlug: slug,
                rawSkillName: rawPath,
                harness: "gemini",
                invokedAt: invokedAt,
                sessionId: sessionId,
                projectPath: nil,
                sourcePath: sourcePath,
                sourceOffset: lineOffset,
                signalKind: .skillMdRead,
                confidence: .medium,
                sourceEventId: stepIndex
            ))
        }
    }

    private static func parseGenericRecord(
        obj: [String: Any],
        lineOffset: Int64,
        harness: String,
        sourcePath: String,
        sessionHint: String?,
        fallbackDate: Date,
        resolver: SkillNameResolver,
        into out: inout [SkillInvocationRecord]
    ) {
        if (obj["type"] as? String) == "system" || (obj["role"] as? String) == "system" {
            return
        }
        let timestampRaw = (obj["timestamp"] as? String) ?? (obj["created_at"] as? String)
        let parsedDate = timestampRaw.flatMap { UsageDateFormat.parseISO($0) } ?? fallbackDate
        let invokedAt = UsageDateFormat.isoString(from: parsedDate)
        let bucket5Min = Int64(floor(parsedDate.timeIntervalSince1970 / 300.0))

        // Check structured tool calls if present
        let candidateToolArrays: [[[String: Any]]] = [
            obj["tool_calls"] as? [[String: Any]],
            (obj["payload"] as? [String: Any])?["tool_calls"] as? [[String: Any]],
            (obj["message"] as? [String: Any])?["content"] as? [[String: Any]],
            obj["content"] as? [[String: Any]]
        ].compactMap { $0 }

        for blocks in candidateToolArrays {
            for block in blocks {
                let toolName = (block["name"] as? String)
                    ?? ((block["function"] as? [String: Any])?["name"] as? String)
                guard let toolName else { continue }
                let lowerTool = toolName.lowercased()
                guard lowerTool.contains("read") || lowerTool.contains("view") || lowerTool == "skill" else {
                    continue
                }
                let args = (block["input"] as? [String: Any])
                    ?? (block["args"] as? [String: Any])
                    ?? (block["arguments"] as? [String: Any])
                if lowerTool == "skill", let rawName = args?["skill"] as? String,
                   let slug = resolver.resolveRawName(rawName)
                {
                    out.append(SkillInvocationRecord(
                        id: SkillInvocationRecord.deterministicId(
                            harness: harness,
                            sessionId: sessionHint,
                            eventAnchor: "generic_skill:\(lineOffset)",
                            skillSlug: slug
                        ),
                        skillSlug: slug,
                        rawSkillName: rawName,
                        harness: harness,
                        invokedAt: invokedAt,
                        sessionId: sessionHint,
                        projectPath: nil,
                        sourcePath: sourcePath,
                        sourceOffset: lineOffset,
                        signalKind: .skillTool,
                        confidence: .high,
                        sourceEventId: block["id"] as? String
                    ))
                } else if let args {
                    let rawPath = (args["path"] as? String)
                        ?? (args["Path"] as? String)
                        ?? (args["file_path"] as? String)
                        ?? (args["AbsolutePath"] as? String)
                    if let rawPath, let slug = resolver.resolveSkillFilePath(rawPath) {
                        out.append(SkillInvocationRecord(
                            id: SkillInvocationRecord.deterministicId(
                                harness: harness,
                                sessionId: sessionHint,
                                eventAnchor: "generic_read:\(bucket5Min)",
                                skillSlug: slug
                            ),
                            skillSlug: slug,
                            rawSkillName: rawPath,
                            harness: harness,
                            invokedAt: invokedAt,
                            sessionId: sessionHint,
                            projectPath: nil,
                            sourcePath: sourcePath,
                            sourceOffset: lineOffset,
                            signalKind: .skillMdRead,
                            confidence: .medium,
                            sourceEventId: block["id"] as? String
                        ))
                    }
                }
            }
        }
    }

    // MARK: - String Extraction Helpers

    private static func extractClaudeText(from content: Any?) -> String {
        if let str = content as? String {
            return str
        }
        if let blocks = content as? [[String: Any]] {
            return blocks.compactMap { block in
                guard (block["type"] as? String) == "text" else { return nil }
                return block["text"] as? String
            }.joined(separator: "\n")
        }
        return ""
    }

    private static func extractTagValues(named tag: String, in text: String) -> [String] {
        let openTag = "<\(tag)>"
        let closeTag = "</\(tag)>"
        var results: [String] = []
        var searchRange = text.startIndex..<text.endIndex
        while let openRange = text.range(of: openTag, range: searchRange) {
            let afterOpen = openRange.upperBound
            guard let closeRange = text.range(of: closeTag, range: afterOpen..<text.endIndex) else { break }
            let val = String(text[afterOpen..<closeRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !val.isEmpty && !val.contains("\n") {
                results.append(val)
            }
            searchRange = closeRange.upperBound..<text.endIndex
        }
        return results
    }

    private static func extractSkillTagBlocks(in text: String) -> [(name: String?, path: String?)] {
        var out: [(name: String?, path: String?)] = []
        var searchRange = text.startIndex..<text.endIndex
        while let openRange = text.range(of: "<skill>", range: searchRange) {
            let afterOpen = openRange.upperBound
            // Bound search to the closing </skill> or next 600 chars so we don't accidentally match later tags
            let limitIndex: String.Index
            if let closeRange = text.range(of: "</skill>", range: afterOpen..<text.endIndex) {
                limitIndex = closeRange.lowerBound
                searchRange = closeRange.upperBound..<text.endIndex
            } else {
                limitIndex = text.index(afterOpen, offsetBy: min(600, text.distance(from: afterOpen, to: text.endIndex)))
                searchRange = limitIndex..<text.endIndex
            }
            let slice = String(text[afterOpen..<limitIndex])
            let name = extractTagValues(named: "name", in: slice).first
            let path = extractTagValues(named: "path", in: slice).first
            if name != nil || path != nil {
                out.append((name: name, path: path))
            }
        }
        return out
    }

    private static func extractCursorAttachedSkills(in text: String) -> [(name: String, path: String?)] {
        guard let openRange = text.range(of: "<manually_attached_skills>") else { return [] }
        let afterOpen = openRange.upperBound
        let endIdx = text.range(of: "</manually_attached_skills>", range: afterOpen..<text.endIndex)?.lowerBound
            ?? text.endIndex
        let block = String(text[afterOpen..<endIdx])
        let lines = block.components(separatedBy: .newlines)

        var out: [(name: String, path: String?)] = []
        var pendingName: String?
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("Skill Name:") {
                if let prev = pendingName {
                    out.append((name: prev, path: nil))
                }
                pendingName = String(trimmed.dropFirst("Skill Name:".count)).trimmingCharacters(in: .whitespaces)
            } else if trimmed.hasPrefix("Path:"), let name = pendingName {
                let path = String(trimmed.dropFirst("Path:".count)).trimmingCharacters(in: .whitespaces)
                out.append((name: name, path: path.isEmpty ? nil : path))
                pendingName = nil
            }
        }
        if let prev = pendingName {
            out.append((name: prev, path: nil))
        }
        return out
    }
}
