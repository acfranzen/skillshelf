import Foundation
import CryptoKit

public enum PathUtils {
    public static func homeDirectory(override: String? = nil) -> String {
        if let override, !override.isEmpty {
            return override
        }
        if let envHome = ProcessInfo.processInfo.environment["SKILLEMETRY_TEST_HOME"], !envHome.isEmpty {
            return envHome
        }
        return FileManager.default.homeDirectoryForCurrentUser.path
    }

    public static func expandTilde(_ raw: String, home: String? = nil) -> String {
        guard !raw.isEmpty else { return "" }
        let resolvedHome = homeDirectory(override: home)
        if raw == "~" {
            return resolvedHome
        }
        if raw.hasPrefix("~/") {
            return (resolvedHome as NSString).appendingPathComponent(String(raw.dropFirst(2)))
        }
        return raw
    }

    public static func toTilde(_ path: String, home: String? = nil) -> String {
        let resolvedHome = homeDirectory(override: home)
        if path == resolvedHome {
            return "~"
        }
        if path.hasPrefix(resolvedHome + "/") {
            return "~" + String(path.dropFirst(resolvedHome.count))
        }
        return path
    }

    public static func formatTitleCase(_ slugOrName: String) -> String {
        let cleaned = slugOrName
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(whereSeparator: { $0.isWhitespace })
        return parts.map { word -> String in
            guard let first = word.first else { return "" }
            return String(first).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    public static func formatBytes(_ bytes: Int) -> String {
        guard bytes > 0 else { return "0 B" }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 {
            return String(format: "%.1f KB", Double(bytes) / 1024.0)
        }
        return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    public static func sha1Prefix(_ input: String, length: Int = 16) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return String(hex.prefix(length))
    }

    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func isoTimestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

public struct ParsedFrontmatter: Sendable {
    public var data: [String: JSONValue]
    public var body: String

    public init(data: [String: JSONValue], body: String) {
        self.data = data
        self.body = body
    }
}

public enum FrontmatterParser {
    internal static func isFenceLine(_ line: String) -> Bool {
        line.hasPrefix("---") && line.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
    }

    internal static func splitFrontmatter(_ normalized: String) -> (yamlLines: [String], bodyLines: [String])? {
        let allLines = normalized.components(separatedBy: "\n")
        guard allLines.count >= 2, isFenceLine(allLines[0]) else {
            return nil
        }
        guard let closeIdx = (1..<allLines.count).first(where: { isFenceLine(allLines[$0]) }) else {
            return nil
        }
        let yamlLines = Array(allLines[1..<closeIdx])
        let bodyLines = closeIdx + 1 < allLines.count ? Array(allLines[(closeIdx + 1)...]) : []
        return (yamlLines, bodyLines)
    }

    internal static func isInlineEmptyMappingLine(_ line: String, key: String) -> Bool {
        guard !line.hasPrefix(" "), !line.hasPrefix("\t") else { return false }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("\(key):") else { return false }
        let rest = String(trimmed.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
        let compact = rest.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
        return compact.isEmpty || compact == "{}" || compact == "null" || compact == "~"
    }

    public static func escapeYamlDoubleQuoted(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
    }

    public static func parse(_ content: String) -> ParsedFrontmatter {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        guard let split = splitFrontmatter(normalized) else {
            return ParsedFrontmatter(data: [:], body: content)
        }

        let lines = split.yamlLines
        var body = split.bodyLines.joined(separator: "\n")
        if body.hasPrefix("\n") {
            body.removeFirst()
        }

        var data: [String: JSONValue] = [:]

        enum BlockMode {
            case list
            case map
            case folded
            case literal
            case multiline
        }

        var currentKey: String?
        var currentMode: BlockMode?
        var textBuffer: [String] = []
        var listBuffer: [JSONValue] = []
        var mapBuffer: [String: JSONValue] = [:]

        func parseScalar(_ rawVal: String) -> JSONValue {
            let compact = rawVal.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\t", with: "")
            if compact == "{}" {
                return .object([:])
            } else if compact == "[]" {
                return .array([])
            } else if (rawVal.hasPrefix("\"") && rawVal.hasSuffix("\"")) || (rawVal.hasPrefix("'") && rawVal.hasSuffix("'")) {
                return .string(unquote(rawVal))
            } else if rawVal.lowercased() == "true" {
                return .bool(true)
            } else if rawVal.lowercased() == "false" {
                return .bool(false)
            } else if let num = Double(rawVal) {
                return .number(num)
            } else {
                return .string(rawVal)
            }
        }

        func flush() {
            guard let key = currentKey, let mode = currentMode else { return }
            switch mode {
            case .folded, .multiline:
                let joined = textBuffer
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " ")
                data[key] = .string(joined)
            case .literal:
                let joined = textBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                data[key] = .string(joined)
            case .list:
                data[key] = .array(listBuffer)
            case .map:
                data[key] = .object(mapBuffer)
            }
            textBuffer.removeAll()
            listBuffer.removeAll()
            mapBuffer.removeAll()
            currentKey = nil
            currentMode = nil
        }

        for i in 0..<lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let isIndented = line.hasPrefix("  ") || line.hasPrefix("\t")

            if (line.hasPrefix("  - ") || line.hasPrefix("- ")), currentMode == .list {
                var item = trimmed
                if item.hasPrefix("-") {
                    item = String(item.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                item = unquote(item)
                listBuffer.append(.string(item))
                continue
            }

            if isIndented, currentMode == .map, let colonIdx = trimmed.firstIndex(of: ":") {
                let subKey = String(trimmed[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let subVal = String(trimmed[trimmed.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if !subKey.isEmpty {
                    mapBuffer[subKey] = parseScalar(subVal)
                }
                continue
            }

            if isIndented, currentKey != nil, let mode = currentMode, mode != .list && mode != .map {
                textBuffer.append(trimmed)
                continue
            }

            if !isIndented, let colonIdx = line.firstIndex(of: ":") {
                flush()
                let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

                if rawVal == ">" || rawVal == ">-" {
                    currentKey = key
                    currentMode = .folded
                } else if rawVal == "|" || rawVal == "|-" {
                    currentKey = key
                    currentMode = .literal
                } else if rawVal.isEmpty {
                    currentKey = key
                    let nextLine = ((i + 1)..<lines.count)
                        .map { lines[$0] }
                        .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") } ?? ""
                    let nextTrimmed = nextLine.trimmingCharacters(in: .whitespaces)
                    let nextIndented = nextLine.hasPrefix("  ") || nextLine.hasPrefix("\t")
                    if nextTrimmed.hasPrefix("-") {
                        currentMode = .list
                    } else if nextIndented && !Self.scalarOnlyKeys.contains(key.lowercased()) && Self.isNestedMapEntryLine(nextTrimmed) {
                        currentMode = .map
                    } else {
                        currentMode = .multiline
                    }
                } else {
                    data[key] = parseScalar(rawVal)
                }
            }
        }

        flush()
        return ParsedFrontmatter(data: data, body: body)
    }

    private static let scalarOnlyKeys: Set<String> = ["name", "description", "summary", "license", "version"]

    private static func isNestedMapEntryLine(_ trimmedLine: String) -> Bool {
        guard let colonIdx = trimmedLine.firstIndex(of: ":") else { return false }
        let keyPart = trimmedLine[..<colonIdx]
        guard !keyPart.isEmpty else { return false }
        let isIdentifier = keyPart.allSatisfy { ch in
            ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "."
        }
        guard isIdentifier else { return false }
        let afterColon = trimmedLine.index(after: colonIdx)
        return afterColon == trimmedLine.endIndex || trimmedLine[afterColon] == " " || trimmedLine[afterColon] == "\t"
    }

    /// Dual-read skill version per agentskills.io spec:
    /// 1) `metadata.version` (official standard)
    /// 2) top-level `version` (legacy / community skills)
    public static func extractVersion(from data: [String: JSONValue]?) -> String? {
        guard let data else { return nil }
        if case .object(let meta) = data["metadata"], let raw = meta["version"] {
            if let formatted = stringifyVersionScalar(raw) {
                return formatted
            }
        }
        if let raw = data["version"] {
            return stringifyVersionScalar(raw)
        }
        return nil
    }

    /// Non-destructively writes or updates `metadata.version: "<version>"` in SKILL.md YAML frontmatter,
    /// preserving all other frontmatter keys, comments, and Markdown body text.
    public static func upsertMetadataVersion(in content: String, version: String) -> String {
        let usesCRLF = content.contains("\r\n")
        let newline = usesCRLF ? "\r\n" : "\n"
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        let escapedVersion = escapeYamlDoubleQuoted(version)

        guard let split = splitFrontmatter(normalized) else {
            let block = "---\nmetadata:\n  version: \"\(escapedVersion)\"\n---\n\n"
            let combined = block + normalized
            return usesCRLF ? combined.replacingOccurrences(of: "\n", with: newline) : combined
        }

        var lines = split.yamlLines

        if let metaIdx = lines.firstIndex(where: { line in
            !line.hasPrefix(" ") && !line.hasPrefix("\t") &&
            line.trimmingCharacters(in: .whitespaces).hasPrefix("metadata:")
        }) {
            if isInlineEmptyMappingLine(lines[metaIdx], key: "metadata") {
                lines[metaIdx] = "metadata:"
            }
            var blockEnd = metaIdx + 1
            var foundVersionIdx: Int?
            var detectedIndent = "  "

            while blockEnd < lines.count {
                let candidate = lines[blockEnd]
                let trimmed = candidate.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("#") {
                    blockEnd += 1
                    continue
                }
                let isIndented = candidate.hasPrefix(" ") || candidate.hasPrefix("\t")
                if !isIndented {
                    break
                }
                if detectedIndent == "  " {
                    let prefixSpaces = candidate.prefix { $0 == " " || $0 == "\t" }
                    if !prefixSpaces.isEmpty {
                        detectedIndent = String(prefixSpaces)
                    }
                }
                if trimmed.hasPrefix("version:") {
                    foundVersionIdx = blockEnd
                }
                blockEnd += 1
            }

            if let vIdx = foundVersionIdx {
                lines[vIdx] = "\(detectedIndent)version: \"\(escapedVersion)\""
            } else {
                lines.insert("\(detectedIndent)version: \"\(escapedVersion)\"", at: metaIdx + 1)
            }
        } else {
            lines.append("metadata:")
            lines.append("  version: \"\(escapedVersion)\"")
        }

        let bodySuffix = split.bodyLines.isEmpty ? "" : "\n" + split.bodyLines.joined(separator: "\n")
        let rebuilt = "---\n" + lines.joined(separator: "\n") + "\n---" + bodySuffix
        return usesCRLF ? rebuilt.replacingOccurrences(of: "\n", with: newline) : rebuilt
    }

    private static func stringifyVersionScalar(_ value: JSONValue) -> String? {
        switch value {
        case .string(let s):
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case .number(let n):
            if n.rounded() == n {
                return String(Int(n))
            }
            return String(n)
        default:
            return nil
        }
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if value.hasPrefix("\"") && value.hasSuffix("\"") {
            let inner = String(value.dropFirst().dropLast())
            var result = ""
            result.reserveCapacity(inner.count)
            var idx = inner.startIndex
            while idx < inner.endIndex {
                let ch = inner[idx]
                if ch == "\\", inner.index(after: idx) < inner.endIndex {
                    let nextIdx = inner.index(after: idx)
                    switch inner[nextIdx] {
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "n": result.append("\n")
                    case "r": result.append("\r")
                    case "t": result.append("\t")
                    default:
                        result.append(ch)
                        result.append(inner[nextIdx])
                    }
                    idx = inner.index(after: nextIdx)
                } else {
                    result.append(ch)
                    idx = inner.index(after: idx)
                }
            }
            return result
        }
        if value.hasPrefix("'") && value.hasSuffix("'") {
            return String(value.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return value
    }
}
