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
    public static func parse(_ content: String) -> ParsedFrontmatter {
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        guard normalized.hasPrefix("---\n") else {
            return ParsedFrontmatter(data: [:], body: content)
        }

        let afterOpening = normalized.dropFirst(4)
        let closingRange = afterOpening.range(of: "\n---\n") ?? afterOpening.range(of: "\n---")
        guard let range = closingRange else {
            return ParsedFrontmatter(data: [:], body: content)
        }

        let rawYaml = String(afterOpening[..<range.lowerBound])
        var body = String(afterOpening[range.upperBound...])
        if body.hasPrefix("\n") {
            body.removeFirst()
        }

        var data: [String: JSONValue] = [:]
        let lines = rawYaml.components(separatedBy: "\n")

        enum BlockMode {
            case list
            case folded
            case literal
            case multiline
        }

        var currentKey: String?
        var currentMode: BlockMode?
        var textBuffer: [String] = []
        var listBuffer: [JSONValue] = []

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
            }
            textBuffer.removeAll()
            listBuffer.removeAll()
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

            if isIndented, currentKey != nil, let mode = currentMode, mode != .list {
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
                    let nextTrimmed = (i + 1 < lines.count) ? lines[i + 1].trimmingCharacters(in: .whitespaces) : ""
                    if nextTrimmed.hasPrefix("-") {
                        currentMode = .list
                    } else {
                        currentMode = .multiline
                    }
                } else {
                    if (rawVal.hasPrefix("\"") && rawVal.hasSuffix("\"")) || (rawVal.hasPrefix("'") && rawVal.hasSuffix("'")) {
                        data[key] = .string(unquote(rawVal))
                    } else if rawVal.lowercased() == "true" {
                        data[key] = .bool(true)
                    } else if rawVal.lowercased() == "false" {
                        data[key] = .bool(false)
                    } else if let num = Double(rawVal) {
                        data[key] = .number(num)
                    } else {
                        data[key] = .string(rawVal)
                    }
                }
            }
        }

        flush()
        return ParsedFrontmatter(data: data, body: body)
    }

    private static func unquote(_ value: String) -> String {
        guard value.count >= 2 else { return value }
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) || (value.hasPrefix("'") && value.hasSuffix("'")) {
            return String(value.dropFirst().dropLast())
        }
        return value
    }
}
