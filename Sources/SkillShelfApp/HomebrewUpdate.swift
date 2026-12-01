import Foundation

/// Only the bundle linked from this tap's installation receipt belongs to Homebrew.
/// A ZIP copy elsewhere on the same Mac still updates through Sparkle.
struct HomebrewUpdate: Equatable, Sendable {
    let brew: URL
    let app: URL
    let receiptVersion: String

    private struct Receipt: Decodable {
        struct Source: Decodable {
            let tap: String
            let version: String
        }
        let source: Source
    }

    static func searchPrefixes(environment: [String: String] = ProcessInfo.processInfo.environment) -> [URL] {
        var paths = ["/opt/homebrew", "/usr/local"]
        if let prefix = environment["HOMEBREW_PREFIX"], prefix.hasPrefix("/") { paths.append(prefix) }
        for entry in (environment["PATH"] ?? "").split(separator: ":") where entry.hasPrefix("/") && entry.hasSuffix("/bin") {
            paths.append(String(entry.dropLast(4)))
        }
        var visited = Set<String>()
        return paths.filter { !$0.isEmpty && visited.insert($0).inserted }.map { URL(fileURLWithPath: $0) }
    }

    static func owner(of app: URL, prefixes: [URL] = searchPrefixes()) -> Self? {
        let files = FileManager.default
        let actualApp = app.resolvingSymlinksInPath().standardizedFileURL
        for prefix in prefixes {
            let brew = prefix.appendingPathComponent("bin/brew")
            let cask = prefix.appendingPathComponent("Caskroom/skillshelf")
            let metadata = cask.appendingPathComponent(".metadata/INSTALL_RECEIPT.json")
            guard files.isExecutableFile(atPath: brew.path),
                  let data = try? Data(contentsOf: metadata),
                  let source = try? JSONDecoder().decode(Receipt.self, from: data).source,
                  source.tap == "acfranzen/tap", validVersion(source.version) else { continue }
            let link = cask.appendingPathComponent(source.version + "/SkillShelf.app")
            guard (try? files.destinationOfSymbolicLink(atPath: link.path)) != nil,
                  link.resolvingSymlinksInPath().standardizedFileURL.path == actualApp.path else { continue }
            return Self(brew: brew, app: actualApp, receiptVersion: source.version)
        }
        return nil
    }

    private static func validVersion(_ version: String) -> Bool {
        version.wholeMatch(of: /(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)/) != nil
    }

    static func offeredVersion(from cask: String, current: String) throws -> String? {
        guard let version = cask.split(whereSeparator: \.isNewline).compactMap({
            $0.wholeMatch(of: /[ \t]*version[ \t]+"([0-9.]+)"[ \t]*/)?.1
        }).first.map(String.init), validVersion(version), validVersion(current) else {
            throw UpdateError.invalidVersion
        }
        return version.compare(current, options: .numeric) == .orderedDescending ? version : nil
    }

    func availableVersion(current: String) async throws -> String? {
        let url = URL(string: "https://raw.githubusercontent.com/acfranzen/homebrew-tap/main/Casks/skillshelf.rb")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let cask = String(data: data, encoding: .utf8) else { throw UpdateError.unavailable }
        return try Self.offeredVersion(from: cask, current: current)
    }

    enum UpdateError: LocalizedError {
        case unavailable, invalidVersion, changedOwner, installationFailed
        var errorDescription: String? {
            switch self {
            case .unavailable: "Couldn’t check SkillShelf’s Homebrew tap. Please try again."
            case .invalidVersion: "The SkillShelf version information could not be read."
            case .installationFailed: "Couldn’t finish the Homebrew update. See ~/Library/Logs/SkillShelf/homebrew-update.log and try again."
            case .changedOwner: "This copy of SkillShelf is no longer managed by its Homebrew tap."
            }
        }
    }

    /// Keep the current process alive until Homebrew has installed and verified the replacement.
    func beginUpgrade(to version: String) async throws {
        guard Self.validVersion(version) else { throw UpdateError.invalidVersion }
        try await Task.detached {
            let prefix = brew.deletingLastPathComponent().deletingLastPathComponent()
            guard let owner = Self.owner(of: app, prefixes: [prefix]) else { throw UpdateError.changedOwner }
            let logs = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask,
                                                   appropriateFor: nil, create: true).appendingPathComponent("Logs/SkillShelf")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            let log = logs.appendingPathComponent("homebrew-update.log")
            try owner.installAndVerify(to: version, log: log)
            _ = try owner.launchHelper(Self.relaunchScript, offered: version, log: log)
        }.value
    }

    func installAndVerify(to version: String, log: URL) throws {
        let install = try launchHelper(Self.installScript, offered: version, log: log)
        install.waitUntilExit()
        guard install.terminationStatus == 0 else { throw UpdateError.installationFailed }
    }

    private func launchHelper(_ script: String, offered: String, log: URL) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", script, "skillshelf-update",
                             brew.path, app.path, offered, receiptVersion,
                             String(ProcessInfo.processInfo.processIdentifier), log.path]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        return process
    }

    private static let installScript = #"""
    brew=$1 app=$2 offered=$3 receipt=$4 log=$6
    umask 077
    export PATH="${brew:h}:/usr/bin:/bin:/usr/sbin:/sbin"
    unset HOMEBREW_CASK_OPTS
    export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_UPGRADE_QUIT_CASKS=1
    export NONINTERACTIVE=1 HOMEBREW_NO_SUDO=1 GIT_TERMINAL_PROMPT=0
    autoload -Uz is-at-least
    exec >"$log" 2>&1 || exit 1
    set -eu
    tap=$("$brew" --repository acfranzen/tap)
    local_version() {
        /usr/bin/sed -nE 's/^[[:space:]]*version[[:space:]]+"([0-9]+\.[0-9]+\.[0-9]+)"[[:space:]]*$/\1/p' "$tap/Casks/skillshelf.rb"
    }
    current=$(local_version)
    if [[ -z "$current" ]] || ! is-at-least "$offered" "$current"; then
        # Only fast-forward a clean main checkout. Leave local tap development alone.
        [[ "$(/usr/bin/git -C "$tap" symbolic-ref --short HEAD)" == main ]]
        [[ -z "$(/usr/bin/git -C "$tap" status --porcelain --untracked-files=no)" ]]
        /usr/bin/git -C "$tap" pull --ff-only origin main
        current=$(local_version)
        [[ -n "$current" ]] && is-at-least "$offered" "$current" || exit 1
    fi
    if [[ "$receipt" == "$current" ]]; then
        "$brew" reinstall --cask --appdir="${app:h}" acfranzen/tap/skillshelf
    else
        "$brew" upgrade --cask --appdir="${app:h}" acfranzen/tap/skillshelf
    fi
    installed=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
    [[ -n "$installed" ]] && is-at-least "$offered" "$installed" || exit 1
    /usr/bin/codesign --verify --deep --strict "$app"
    /usr/sbin/spctl --assess --type execute "$app"
    """#

    // Launch Services must start the verified executable rather than reactivate the old process.
    private static let relaunchScript = #"""
    parent=$5 app=$2
    for i in {1..300}; do
        kill -0 "$parent" 2>/dev/null || exec /usr/bin/open -n -a "$app" --args --popover
        /bin/sleep 0.1
    done
    /usr/bin/osascript -e 'display alert "SkillShelf is updated" message "Quit SkillShelf and reopen it to finish the restart."'
    """#
}
