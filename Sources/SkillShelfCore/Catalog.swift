import Foundation

public enum HarnessCatalog {
    public static let cloudExportHarnessKeys: Set<String> = ["grok-bot", "claude-duet", "dot"]

    public static let nativeSharedAgentsApps: Set<String> = [
        "muse", "codex", "cursor", "gemini", "copilot", "windsurf", "opencode", "aider"
    ]

    public static func knownApps(home: String? = nil) -> [AppDefinition] {
        let h = PathUtils.homeDirectory(override: home)
        return [
            AppDefinition(key: "claude", label: "Claude Code", globalPath: "\(h)/.claude/skills", projectRelativePath: ".claude/skills", iconName: "terminal", deliveryKind: .localDir),
            AppDefinition(key: "claude-desktop", label: "Claude Desktop", globalPath: "\(h)/Library/Application Support/Claude/local-agent-mode-sessions/skills-plugin", iconName: "desktopcomputer", deliveryKind: .localManifest),
            AppDefinition(key: "claude-duet", label: "Claude Duet", globalPath: "\(h)/.skillemetry/exports/targets/claude-duet", iconName: "icloud.and.arrow.up", deliveryKind: .cloudExport),
            AppDefinition(key: "grok-bot", label: "Grok Bot", globalPath: "\(h)/.skillemetry/exports/targets/grok-bot", iconName: "sparkles", deliveryKind: .cloudExport),
            AppDefinition(key: "grok", label: "Grok CLI", globalPath: "\(h)/.grok/skills", projectRelativePath: ".grok/skills", iconName: "bolt.horizontal", deliveryKind: .localDir),
            AppDefinition(key: "dot", label: "Dot", globalPath: "\(h)/.skillemetry/exports/targets/dot", iconName: "circle.grid.cross", deliveryKind: .cloudExport),
            AppDefinition(key: "muse", label: "Muse", globalPath: "\(h)/.config/muse/skills", projectRelativePath: ".agents/skills", iconName: "wand.and.stars", deliveryKind: .localDir),
            AppDefinition(key: "codex", label: "Codex", globalPath: "\(h)/.codex/skills", projectRelativePath: ".codex/skills", iconName: "chevron.left.forwardslash.chevron.right", deliveryKind: .localDir),
            AppDefinition(key: "cursor", label: "Cursor", globalPath: "\(h)/.cursor/skills", projectRelativePath: ".cursor/skills", iconName: "cursorarrow.rays", deliveryKind: .localDir),
            AppDefinition(key: "gemini", label: "Antigravity", globalPath: "\(h)/.gemini/config/skills", projectRelativePath: ".agents/skills", iconName: "sparkles.rectangle.stack", deliveryKind: .localDir),
            AppDefinition(key: "openclaw", label: "OpenClaw", globalPath: "\(h)/.openclaw/skills", projectRelativePath: ".openclaw/skills", iconName: "shippingbox", deliveryKind: .localDir),
            AppDefinition(key: "kiro", label: "Kiro", globalPath: "\(h)/.kiro/skills", projectRelativePath: ".kiro/skills", iconName: "hammer", deliveryKind: .localDir),
            AppDefinition(key: "copilot", label: "Copilot", globalPath: "\(h)/.copilot/skills", projectRelativePath: ".copilot/skills", iconName: "airplane", deliveryKind: .localDir),
            AppDefinition(key: "hermes", label: "Hermes", globalPath: "\(h)/.hermes/skills", projectRelativePath: ".hermes/skills", iconName: "paperplane", deliveryKind: .localDir),
            AppDefinition(key: "opencode", label: "OpenCode", globalPath: "\(h)/.config/opencode/skills", iconName: "curlybraces", deliveryKind: .localDir),
            AppDefinition(key: "windsurf", label: "Windsurf", globalPath: "\(h)/.codeium/windsurf/skills", iconName: "wind", deliveryKind: .localDir),
            AppDefinition(key: "continue", label: "Continue", globalPath: "\(h)/.continue/skills", iconName: "arrow.forward.circle", deliveryKind: .localDir),
            AppDefinition(key: "aider", label: "Aider", globalPath: "\(h)/.aider-desk/skills", projectRelativePath: ".aider-desk/skills", iconName: "wrench.and.screwdriver", deliveryKind: .localDir)
        ]
    }

    public static func extraAppPaths(home: String? = nil) -> [(app: String, path: String)] {
        let h = PathUtils.homeDirectory(override: home)
        return [
            ("cursor", "\(h)/.cursor/skills-cursor"),
            ("cursor", "\(h)/.cursor/rules"),
            ("cursor", "\(h)/.cursor/plugins"),
            ("gemini", "\(h)/.gemini/skills"),
            ("gemini", "\(h)/.gemini/config/plugins"),
            ("gemini", "\(h)/.gemini/plugins"),
            ("gemini", "\(h)/.gemini/antigravity/builtin/skills"),
            ("gemini", "\(h)/.gemini/antigravity/skills"),
            ("claude", "\(h)/.claude/plugins"),
            ("codex", "\(h)/.codex/plugins"),
            ("codex", "\(h)/.codex/superpowers/skills"),
            ("grok", "\(h)/.grok"),
            ("muse", "\(h)/.muse/skills")
        ]
    }

    public static func appLabel(for key: String) -> String {
        let map: [String: String] = [
            "claude": "Claude Code",
            "claude-code": "Claude Code",
            "claude-desktop": "Claude Desktop",
            "claude-duet": "Claude Duet",
            "grok-bot": "Grok Bot",
            "grok": "Grok CLI",
            "dot": "Dot",
            "muse": "Muse",
            "codex": "Codex",
            "cursor": "Cursor",
            "gemini": "Antigravity",
            "openclaw": "OpenClaw",
            "kiro": "Kiro",
            "copilot": "Copilot",
            "hermes": "Hermes",
            "opencode": "OpenCode",
            "universal": "Universal",
            "windsurf": "Windsurf",
            "continue": "Continue",
            "aider": "Aider",
            "shared": "skills.sh"
        ]
        if let mapped = map[key] { return mapped }
        guard let first = key.first else { return key }
        return String(first).uppercased() + key.dropFirst()
    }

    public static func appSymbol(for key: String) -> String {
        switch key {
        case "claude", "claude-code": return "terminal"
        case "claude-desktop": return "desktopcomputer"
        case "claude-duet": return "icloud.and.arrow.up"
        case "codex": return "chevron.left.forwardslash.chevron.right"
        case "cursor": return "cursorarrow.rays"
        case "gemini": return "sparkles.rectangle.stack"
        case "grok", "grok-bot": return "bolt.horizontal"
        case "dot": return "circle.grid.cross"
        case "muse": return "wand.and.stars"
        case "copilot": return "airplane"
        case "windsurf": return "wind"
        default: return "cpu"
        }
    }

    public static let ignoredDirNames: Set<String> = [
        "node_modules", ".git", ".github", ".gitlab", ".next", "dist", "build", ".build",
        "out", ".out", "library", "venv", ".venv", "cv_env", "env", ".env",
        "virtualenvs", ".virtualenvs", "site-packages", "dist-packages",
        ".cache", "cache", "caches", "cacheddata", "code cache", "gpucache", "dawncache",
        "blob_storage", ".turbo", ".cargo", ".rustup", "target", ".npm", ".nvm", ".pnpm", ".yarn",
        "applications", "system", "tmp", "temp", ".tmp", ".temp", "scratch", ".scratch",
        "scheduled-tasks", "scheduled_tasks", "cron", "crons", "brain", ".system_generated",
        "logs", "tasks", "transcripts", "conversations", "history", "chat-history", "sessions",
        ".tempmediastorage", ".user_uploaded", ".ds_store", "__pycache__", ".pytest_cache",
        ".mypy_cache", ".ruff_cache", "backups", "backup", "archive", "archives",
        "trash", ".trash", ".claude-worktrees", "worktrees"
    ]

    public static func isAlwaysIgnoredEntry(_ name: String) -> Bool {
        name == ".DS_Store" || name == "__MACOSX" || name == ".git"
    }

    public static func isIgnoredEntry(_ name: String, isDirectory: Bool) -> Bool {
        if isAlwaysIgnoredEntry(name) { return true }
        return isDirectory && isIgnoredDir(name)
    }

    public static func isIgnoredDir(_ dirName: String) -> Bool {
        let lower = dirName.lowercased()
        if ignoredDirNames.contains(lower) { return true }
        let stripped = lower.replacingOccurrences(of: "^[._]+", with: "", options: .regularExpression)
        if ignoredDirNames.contains(stripped) { return true }
        if lower.hasPrefix("venv") || lower.hasSuffix("env") || lower.contains("virtualenv") { return true }
        if lower.contains("site-packages") || lower.contains("dist-packages") { return true }
        if lower.contains("cache") && !lower.contains("skill") { return true }
        return false
    }

    public static func resolveStore(realPath: String, home: String? = nil) -> SkillStore {
        let h = PathUtils.homeDirectory(override: home)
        let parent = (realPath as NSString).deletingLastPathComponent

        if parent == "\(h)/.agents/skills" || parent == "\(h)/.config/agents/skills" {
            return SkillStore(key: "shared", label: "skills.sh", path: "~/.agents/skills", category: .shared)
        }
        if parent.contains("/Library/Application Support/Claude/local-agent-mode-sessions") ||
            parent.contains("/Claude/local-agent-mode-sessions") ||
            parent.contains("/Claude Extensions") {
            return SkillStore(key: "claude-desktop-home", label: "Claude Desktop folder", path: "~/Library/Application Support/Claude/.../skills", category: .app, appKey: "claude-desktop")
        }
        if parent == "\(h)/.claude/skills" {
            return SkillStore(key: "claude-home", label: "Claude Code folder", path: "~/.claude/skills", category: .app, appKey: "claude")
        }
        if parent == "\(h)/.codex/skills" {
            return SkillStore(key: "codex-home", label: "Codex folder", path: "~/.codex/skills", category: .app, appKey: "codex")
        }
        if parent == "\(h)/.grok/skills" {
            return SkillStore(key: "grok-home", label: "Grok CLI folder", path: "~/.grok/skills", category: .app, appKey: "grok")
        }
        if parent == "\(h)/.config/muse/skills" || parent == "\(h)/.muse/skills" {
            return SkillStore(key: "muse-home", label: "Muse folder", path: "~/.config/muse/skills", category: .app, appKey: "muse")
        }
        if parent == "\(h)/.openclaw/skills" {
            return SkillStore(key: "openclaw-home", label: "OpenClaw folder", path: "~/.openclaw/skills", category: .app, appKey: "openclaw")
        }
        if parent == "\(h)/.kiro/skills" {
            return SkillStore(key: "kiro-home", label: "Kiro folder", path: "~/.kiro/skills", category: .app, appKey: "kiro")
        }
        if parent == "\(h)/.cursor/skills" || parent == "\(h)/.cursor/skills-cursor" ||
            parent.hasPrefix("\(h)/.cursor/skills/") || parent.hasPrefix("\(h)/.cursor/skills-cursor/") {
            return SkillStore(key: "cursor-home", label: "Cursor folder", path: "~/.cursor/skills", category: .app, appKey: "cursor")
        }
        if parent == "\(h)/.gemini/skills" || parent == "\(h)/.gemini/config/skills" ||
            parent.contains("/.gemini/antigravity/builtin/skills") || parent.contains("/.gemini/antigravity/skills") {
            return SkillStore(key: "gemini-home", label: "Antigravity folder", path: "~/.gemini/config/skills", category: .app, appKey: "gemini")
        }

        // Plugin packs
        if parent.contains("/.gemini/config/plugins/superpowers") || parent.contains("/.gemini/plugins/superpowers") || parent.contains("/superpowers/skills") {
            return SkillStore(key: "gemini-plugin-superpowers", label: "Superpowers Suite", path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "gemini")
        }
        if parent.contains("/.gemini/config/plugins/chrome-devtools-plugin") || parent.contains("/chrome-devtools-plugin/skills") {
            return SkillStore(key: "gemini-plugin-chrome-devtools", label: "Chrome DevTools Suite", path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "gemini")
        }
        if parent.contains("/.gemini/config/plugins/modern-web-guidance-plugin") || parent.contains("/modern-web-guidance-plugin/skills") {
            return SkillStore(key: "gemini-plugin-modern-web-guidance", label: "Modern Web Guidance", path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "gemini")
        }
        if parent.contains("/.gemini/config/plugins/") || parent.contains("/.gemini/plugins/") {
            let rawName = extractPluginName(from: realPath) ?? "plugin"
            return SkillStore(key: "gemini-plugin-\(rawName.lowercased())", label: PathUtils.formatTitleCase(rawName), path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "gemini")
        }
        if parent.contains("/.claude/plugins/") {
            let rawName = extractPluginName(from: realPath) ?? "plugin"
            return SkillStore(key: "claude-plugin-\(rawName.lowercased())", label: PathUtils.formatTitleCase(rawName), path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "claude")
        }
        if parent.contains("/.codex/plugins/") || parent.contains("/.codex/superpowers") {
            let rawName = extractPluginName(from: realPath) ?? "superpowers"
            return SkillStore(key: "codex-plugin-\(rawName.lowercased())", label: PathUtils.formatTitleCase(rawName), path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "codex")
        }
        if parent.contains("/.cursor/plugins/") {
            let rawName = extractPluginName(from: realPath) ?? "plugin"
            return SkillStore(key: "cursor-plugin-\(rawName.lowercased())", label: PathUtils.formatTitleCase(rawName), path: PathUtils.toTilde(parent, home: h), category: .plugin, appKey: "cursor")
        }

        // Nested subdirectories inside harness homes
        if parent.hasPrefix("\(h)/.agents/") || parent.hasPrefix("\(h)/.config/agents/") {
            return SkillStore(key: "shared", label: "skills.sh", path: "~/.agents/skills", category: .shared)
        }
        if parent.hasPrefix("\(h)/.claude/") {
            return SkillStore(key: "claude-home", label: "Claude Code folder", path: "~/.claude/skills", category: .app, appKey: "claude")
        }
        if parent.hasPrefix("\(h)/.codex/") {
            return SkillStore(key: "codex-home", label: "Codex folder", path: "~/.codex/skills", category: .app, appKey: "codex")
        }
        if parent.hasPrefix("\(h)/.cursor/") {
            return SkillStore(key: "cursor-home", label: "Cursor folder", path: "~/.cursor/skills", category: .app, appKey: "cursor")
        }
        if parent.hasPrefix("\(h)/.gemini/") {
            return SkillStore(key: "gemini-home", label: "Antigravity folder", path: "~/.gemini/config/skills", category: .app, appKey: "gemini")
        }
        if parent.hasPrefix("\(h)/.grok/") {
            return SkillStore(key: "grok-home", label: "Grok CLI folder", path: "~/.grok/skills", category: .app, appKey: "grok")
        }
        if parent.hasPrefix("\(h)/.openclaw/") {
            return SkillStore(key: "openclaw-home", label: "OpenClaw folder", path: "~/.openclaw/skills", category: .app, appKey: "openclaw")
        }
        if parent.hasPrefix("\(h)/.kiro/") {
            return SkillStore(key: "kiro-home", label: "Kiro folder", path: "~/.kiro/skills", category: .app, appKey: "kiro")
        }
        if parent.hasPrefix("\(h)/.muse/") || parent.hasPrefix("\(h)/.config/muse/") {
            return SkillStore(key: "muse-home", label: "Muse folder", path: "~/.config/muse/skills", category: .app, appKey: "muse")
        }

        if let projName = extractProjectName(from: realPath) {
            let pretty = PathUtils.formatTitleCase(projName)
            return SkillStore(
                key: "project-\(projName.lowercased())",
                label: "\(pretty) project",
                path: PathUtils.toTilde(parent, home: h),
                category: .project
            )
        }

        if parent.hasPrefix("\(h)/Downloads") {
            return SkillStore(key: "downloads", label: "Downloads", path: "~/Downloads", category: .project)
        }

        let normalized = PathUtils.toTilde(parent, home: h)
        let safeKey = normalized.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
        return SkillStore(key: safeKey, label: normalized, path: normalized, category: .project)
    }

    public static func detectAppFromFoundPath(
        _ foundPath: String,
        customHarnesses: [CustomHarness] = [],
        home: String? = nil
    ) -> String? {
        let h = PathUtils.homeDirectory(override: home)
        let rel = foundPath.hasPrefix(h) ? String(foundPath.dropFirst(h.count)) : foundPath

        for ch in customHarnesses {
            let chFull = PathUtils.expandTilde(ch.globalPath, home: h)
            if foundPath.contains(chFull) {
                return ch.key
            }
        }

        if rel.contains("/Library/Application Support/Claude/local-agent-mode-sessions") ||
            rel.contains("/Claude/local-agent-mode-sessions") ||
            rel.contains("/Claude Extensions") {
            return "claude-desktop"
        }
        if rel.contains("/.claude/skills") || rel.contains("/.claude/plugins") { return "claude" }
        if rel.contains("/.codex/skills") || rel.contains("/.codex/superpowers") || rel.contains("/.codex/plugins") { return "codex" }
        if rel.contains("/.grok/skills") { return "grok" }
        if rel.contains("/.config/muse/skills") || rel.contains("/.muse/skills") { return "muse" }
        if rel.contains("/.openclaw/skills") { return "openclaw" }
        if rel.contains("/.kiro/skills") { return "kiro" }
        if rel.contains("/.cursor/skills") || rel.contains("/.cursor/skills-cursor") || rel.contains("/.cursor/rules") || rel.contains("/.cursor/plugins") { return "cursor" }
        if rel.contains("/.gemini/skills") || rel.contains("/.gemini/config/skills") || rel.contains("/.gemini/config/plugins") || rel.contains("/.gemini/plugins") || rel.contains("/.gemini/antigravity") { return "gemini" }
        if rel.contains("/.copilot/skills") { return "copilot" }
        if rel.contains("/.hermes/skills") { return "hermes" }
        if rel.contains("/.config/opencode/skills") { return "opencode" }
        if rel.contains("/.config/agents/skills") { return "universal" }
        if rel.contains("/.codeium/windsurf/skills") { return "windsurf" }
        if rel.contains("/.continue/skills") { return "continue" }
        if rel.contains("/.aider-desk/skills") || rel.contains("/.aider/skills") { return "aider" }
        return nil
    }

    public static func groupSkillsIntoPacks(_ skills: [Skill]) -> (packs: [ShelfPack], standalone: [Skill]) {
        var buckets: [String: (name: String, label: String, description: String, skills: [Skill])] = [:]
        var standalone: [Skill] = []

        for skill in skills {
            let p = skill.realPath
            var packKey: String?
            var packName = ""
            var packLabel = ""
            var packDesc = ""

            if p.contains("/plugins/superpowers") || p.contains(".codex/superpowers") || skill.store.key == "superpowers-pack" || skill.store.key.contains("superpowers") {
                packKey = "superpowers"
                packName = "obra/superpowers"
                packLabel = "Superpowers Suite"
                packDesc = "Core agentic software engineering capabilities: planning, TDD, debugging, code review, and worktrees."
            } else if p.contains("/plugins/chrome-devtools-plugin") || skill.store.key.contains("chrome-devtools") {
                packKey = "chrome-devtools"
                packName = "google/chrome-devtools-plugin"
                packLabel = "Chrome DevTools Suite"
                packDesc = "Browser automation, performance profiling, accessibility auditing, and memory leak diagnosis."
            } else if p.contains("/plugins/modern-web-guidance-plugin") || skill.store.key.contains("modern-web-guidance") {
                packKey = "modern-web-guidance"
                packName = "google/modern-web-guidance-plugin"
                packLabel = "Modern Web Guidance"
                packDesc = "Best practices and modern web development guidance for agents."
            } else if p.contains("/plugins/"), let pluginRaw = extractPluginSkillsOwner(from: p) {
                packKey = "plugin-\(pluginRaw.lowercased())"
                packName = pluginRaw
                packLabel = "\(PathUtils.formatTitleCase(pluginRaw)) Plugin"
                packDesc = "Bundled agent plugin package with \(pluginRaw) workflow skills."
            }

            if let key = packKey {
                var entry = buckets[key] ?? (packName, packLabel, packDesc, [])
                entry.skills.append(skill)
                buckets[key] = entry
            } else {
                standalone.append(skill)
            }
        }

        var packs: [ShelfPack] = []
        for (key, value) in buckets {
            let harnesses = Array(Set(value.skills.flatMap { $0.apps.filter { $0.enabled && $0.kind != .broken }.map(\.app) })).sorted()
            packs.append(
                ShelfPack(
                    id: key,
                    name: value.name,
                    label: value.label,
                    description: value.description,
                    skills: value.skills.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending },
                    harnesses: harnesses
                )
            )
        }

        packs.sort { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
        standalone.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return (packs, standalone)
    }

    private static func extractPluginName(from realPath: String) -> String? {
        let components = realPath.split(separator: "/").map(String.init)
        if let idx = components.firstIndex(of: "plugins"), idx + 1 < components.count {
            return components[idx + 1]
        }
        return nil
    }

    private static func extractPluginSkillsOwner(from realPath: String) -> String? {
        let components = realPath.split(separator: "/").map(String.init)
        for i in 0..<(components.count - 2) {
            if components[i] == "plugins" && components[i + 2] == "skills" {
                return components[i + 1]
            }
        }
        return nil
    }

    private static func extractProjectName(from realPath: String) -> String? {
        let components = realPath.split(separator: "/").map(String.init)
        guard components.count >= 3 else { return nil }
        let agentDots: Set<String> = [
            ".claude", ".agents", ".cursor", ".codex", ".gemini",
            ".copilot", ".hermes", ".grok", ".muse", ".openclaw", ".kiro"
        ]
        for i in 1..<(components.count - 1) {
            if agentDots.contains(components[i]) && components[i + 1] == "skills" {
                return components[i - 1]
            }
        }
        return nil
    }
}
