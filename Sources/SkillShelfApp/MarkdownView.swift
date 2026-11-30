import SwiftUI

// MARK: - Rich Native SwiftUI Markdown Renderer for SKILL.md

/// Main-actor bounded cache for parsed Markdown blocks & inline `AttributedString` spans.
/// Eliminates the synchronous parse/regex stall when opening the Skill Inspector or Quick Look.
@MainActor
private enum MarkdownParseCache {
    private static var blocksBySource: [Int: (source: String, blocks: [MarkdownBlock])] = [:]
    private static var inlineByText: [Int: (raw: String, attributed: AttributedString)] = [:]
    private static let maxBlockEntries = 128
    private static let maxInlineEntries = 1024

    static func blocks(for source: String) -> [MarkdownBlock] {
        let key = source.hashValue
        if let hit = blocksBySource[key], hit.source == source {
            return hit.blocks
        }
        let parsed = MarkdownBlockParser.parse(source)
        if blocksBySource.count >= maxBlockEntries {
            blocksBySource.removeAll(keepingCapacity: true)
        }
        blocksBySource[key] = (source, parsed)
        return parsed
    }

    static func inlineAttributed(for raw: String) -> AttributedString? {
        let key = raw.hashValue
        if let hit = inlineByText[key], hit.raw == raw {
            return hit.attributed
        }
        guard let attr = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) else {
            return nil
        }
        if inlineByText.count >= maxInlineEntries {
            inlineByText.removeAll(keepingCapacity: true)
        }
        inlineByText[key] = (raw, attr)
        return attr
    }
}

struct MarkdownDocumentView: View {
    let source: String
    private let blocks: [MarkdownBlock]

    init(source: String) {
        self.source = source
        self.blocks = MarkdownParseCache.blocks(for: source)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 15) {
            if blocks.isEmpty {
                Text("Prompt content is not available.")
                    .font(.system(size: 15.5))
                    .italic()
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                    renderBlock(block)
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func renderBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            inlineMarkdownText(text)
                .font(.system(size: headingSize(level), weight: .bold))
                .padding(.top, level == 1 ? 4 : 8)

        case .paragraph(let text):
            inlineMarkdownText(text)
                .font(.system(size: 15.5))
                .lineSpacing(5)
                .foregroundStyle(.primary.opacity(0.92))

        case .codeBlock(let lang, let code):
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(lang.isEmpty ? "code" : lang)
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(code, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy snippet")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.primary.opacity(0.05))

                ScrollView(.horizontal, showsIndicators: true) {
                    Text(code)
                        .font(.system(size: 13.5, design: .monospaced))
                        .lineSpacing(3)
                        .foregroundStyle(.primary.opacity(0.92))
                        .padding(14)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                    )
            )

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("•")
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(.secondary)
                        inlineMarkdownText(item)
                            .font(.system(size: 15.5))
                            .lineSpacing(4)
                    }
                }
            }

        case .numberedList(let items):
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(items.enumerated()), id: \.offset) { idx, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(idx + 1).")
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 24, alignment: .trailing)
                        inlineMarkdownText(item)
                            .font(.system(size: 15.5))
                            .lineSpacing(4)
                    }
                }
            }

        case .blockquote(let text):
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.accentColor)
                    .frame(width: 3.5)
                inlineMarkdownText(text)
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 3)
            }
            .padding(.leading, 2)

        case .table(let headers, let rows):
            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(headers.enumerated()), id: \.offset) { _, h in
                            inlineMarkdownText(h)
                                .font(.system(size: 13.5, weight: .semibold))
                                .frame(minWidth: 125, maxWidth: 260, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                    }
                    .background(Color.primary.opacity(0.06))

                    ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                        Divider().opacity(0.4)
                        HStack(spacing: 0) {
                            ForEach(0..<headers.count, id: \.self) { cIdx in
                                let cell = cIdx < row.count ? row[cIdx] : ""
                                inlineMarkdownText(cell)
                                    .font(.system(size: 13.5))
                                    .frame(minWidth: 125, maxWidth: 260, alignment: .leading)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                            }
                        }
                        .background(rIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.02))
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }

        case .rule:
            Divider().padding(.vertical, 6)
        }
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return 24
        case 2: return 19
        case 3: return 16.5
        default: return 15.5
        }
    }

    private func inlineMarkdownText(_ raw: String) -> Text {
        if let attr = MarkdownParseCache.inlineAttributed(for: raw) {
            return Text(attr)
        }
        return Text(raw)
    }
}

private enum MarkdownBlock {
    case heading(Int, String)
    case paragraph(String)
    case codeBlock(String, String)
    case bulletList([String])
    case numberedList([String])
    case blockquote(String)
    case table([String], [[String]])
    case rule
}

private enum MarkdownBlockParser {
    static func parse(_ source: String) -> [MarkdownBlock] {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var i = 0

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // Fenced code block
            if trimmed.hasPrefix("```") {
                let lang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    codeLines.append(lines[i])
                    i += 1
                }
                if i < lines.count { i += 1 }
                blocks.append(.codeBlock(lang, codeLines.joined(separator: "\n")))
                continue
            }

            // Horizontal rule
            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(.rule)
                i += 1
                continue
            }

            // Heading
            if trimmed.hasPrefix("#") {
                let hashes = trimmed.prefix { $0 == "#" }
                let level = min(hashes.count, 4)
                let rest = trimmed.dropFirst(hashes.count)
                if rest.first == " " {
                    blocks.append(.heading(level, rest.trimmingCharacters(in: .whitespaces)))
                    i += 1
                    continue
                }
            }

            // Pipe Table
            if trimmed.hasPrefix("|"), i + 1 < lines.count {
                let nextTrim = lines[i + 1].trimmingCharacters(in: .whitespaces)
                if nextTrim.hasPrefix("|") && nextTrim.contains("---") {
                    let headers = parsePipeRow(trimmed)
                    i += 2
                    var rows: [[String]] = []
                    while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                        rows.append(parsePipeRow(lines[i].trimmingCharacters(in: .whitespaces)))
                        i += 1
                    }
                    blocks.append(.table(headers, rows))
                    continue
                }
            }

            // Blockquote
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(">") {
                    var q = lines[i].trimmingCharacters(in: .whitespaces)
                    q.removeFirst()
                    quoteLines.append(q.trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                blocks.append(.blockquote(quoteLines.joined(separator: " ")))
                continue
            }

            // Bullet list
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("- ") || t.hasPrefix("* ") {
                        items.append(String(t.dropFirst(2)))
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.bulletList(items))
                continue
            }

            // Numbered list (zero-regex fast prefix scan)
            if Self.orderedListContent(from: trimmed) != nil {
                var items: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    if let content = Self.orderedListContent(from: t) {
                        items.append(content)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.numberedList(items))
                continue
            }

            // Paragraph
            var para: [String] = []
            while i < lines.count {
                let t = lines[i].trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("```") || t.hasPrefix("- ") || t.hasPrefix("* ") || t.hasPrefix(">") || t.hasPrefix("|") {
                    break
                }
                para.append(t)
                i += 1
            }
            if !para.isEmpty {
                blocks.append(.paragraph(para.joined(separator: " ")))
            } else {
                i += 1
            }
        }

        return blocks
    }

    private static func orderedListContent(from trimmed: String) -> String? {
        var idx = trimmed.startIndex
        var sawDigit = false
        while idx < trimmed.endIndex, trimmed[idx].isASCII && trimmed[idx].isNumber {
            sawDigit = true
            idx = trimmed.index(after: idx)
        }
        guard sawDigit, idx < trimmed.endIndex, trimmed[idx] == "." else { return nil }
        idx = trimmed.index(after: idx)
        guard idx < trimmed.endIndex, trimmed[idx] == " " || trimmed[idx] == "\t" else { return nil }
        while idx < trimmed.endIndex, trimmed[idx] == " " || trimmed[idx] == "\t" {
            idx = trimmed.index(after: idx)
        }
        return String(trimmed[idx...])
    }

    private static func parsePipeRow(_ row: String) -> [String] {
        var inner = row
        if inner.hasPrefix("|") { inner.removeFirst() }
        if inner.hasSuffix("|") { inner.removeLast() }
        return inner.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }
}
