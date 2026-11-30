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
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let cask = String(data: data, encoding: .utf8) else { throw UpdateError.unavailable }
        return try Self.offeredVersion(from: cask, current: current)
    }

    enum UpdateError: LocalizedError {
        case unavailable, invalidVersion, changedOwner
        var errorDescription: String? {
            switch self {
            case .unavailable: "Couldn’t check SkillShelf’s Homebrew tap. Please try again."
            case .invalidVersion: "The SkillShelf version information could not be read."
            case .changedOwner: "This copy of SkillShelf is no longer managed by its Homebrew tap."
            }
        }
    }

    /// The caller quits only after this succeeds. The helper survives replacement of the bundle.
    func beginUpgrade(to version: String) throws {
        let prefix = brew.deletingLastPathComponent().deletingLastPathComponent()
        guard Self.validVersion(version) else { throw UpdateError.invalidVersion }
        guard Self.owner(of: app, prefixes: [prefix]) == self else { throw UpdateError.changedOwner }
        let logs = try FileManager.default.url(for: .libraryDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true).appendingPathComponent("Logs/SkillShelf")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let log = logs.appendingPathComponent("homebrew-update.log")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-f", "-c", Self.upgradeScript, "skillshelf-update", brew.path, app.path,
                             version, receiptVersion, String(ProcessInfo.processInfo.processIdentifier), log.path]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    // Paths and versions travel as separate arguments. The shell receives no executable text from the tap.
    static let upgradeScript = #"""
    brew=$1 app=$2 offered=$3 receipt=$4 parent=$5 log=$6
    umask 077
    exec >"$log" 2>&1 || exit 1
    export PATH="${brew:h}:/usr/bin:/bin:/usr/sbin:/sbin"
    unset HOMEBREW_CASK_OPTS
    export HOMEBREW_NO_AUTO_UPDATE=1
    autoload -Uz is-at-least
    for i in {1..300}; do
        kill -0 "$parent" 2>/dev/null || break
        /bin/sleep 0.1
    done
    if kill -0 "$parent" 2>/dev/null; then exit 1; fi
    upgrade() {
        "$brew" update || return 1
        if is-at-least "$offered" "$receipt"; then
            "$brew" reinstall --cask --appdir="${app:h}" acfranzen/tap/skillshelf || return 1
        else
            "$brew" upgrade --cask --appdir="${app:h}" acfranzen/tap/skillshelf || return 1
        fi
        local installed=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app/Contents/Info.plist")
        [[ -n "$installed" ]] && is-at-least "$offered" "$installed" || return 1
        /usr/bin/codesign --verify --deep --strict "$app" || return 1
        /usr/sbin/spctl --assess --type execute "$app" || return 1
    }
    if ! upgrade; then
        /usr/bin/osascript -e 'display alert "SkillShelf couldn’t finish updating" message "See ~/Library/Logs/SkillShelf/homebrew-update.log for details. You can retry with brew update and brew upgrade --cask acfranzen/tap/skillshelf." as warning'
        exit 1
    fi
    /usr/bin/open "$app"
    """#
}
