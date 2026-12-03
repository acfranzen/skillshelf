import Foundation
import zlib

public enum ZipValidationError: Error, LocalizedError, Sendable {
    case invalidArchive(String)
    case unsafePath(String)
    case unsupportedFileType(String)
    case tooManyFiles(Int, max: Int)
    case exceedsMaxSize(UInt64, max: UInt64)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail):
            return "Invalid ZIP archive: \(detail)"
        case .unsafePath(let path):
            return "ZIP archive contains unsafe entry path: '\(path)'"
        case .unsupportedFileType(let path):
            return "ZIP archive contains disallowed symlink or special file: '\(path)'"
        case .tooManyFiles(let count, let max):
            return "ZIP archive contains too many entries (\(count) > \(max))."
        case .exceedsMaxSize(let bytes, let max):
            return "ZIP archive uncompressed size exceeds limit (\(bytes) > \(max) bytes)."
        }
    }
}

public enum ZipArchiveWriter {
    /// Parses EOCD + Central Directory (and validates corresponding local headers) to block Zip Slip,
    /// symlink/device/FIFO extraction, and zip bombs before handing archive bytes to external extractors.
    public static func validateZipEntries(
        _ data: Data,
        maxFiles: Int = 500,
        maxTotalUncompressedBytes: UInt64 = 50_000_000
    ) throws {
        let count = data.count
        guard count >= 22 else {
            throw ZipValidationError.invalidArchive("Archive is smaller than minimum ZIP EOCD size.")
        }

        // Locate EOCD record from the end of the archive (max ZIP comment length is 65535 bytes)
        let minSearch = max(0, count - 22 - 65535)
        var eocdOffset: Int?
        var pos = count - 22
        while pos >= minSearch {
            if data.readUInt32LE(at: pos) == 0x06054b50 {
                let commentLen = Int(data.readUInt16LE(at: pos + 20))
                if pos + 22 + commentLen == count {
                    eocdOffset = pos
                    break
                }
            }
            pos -= 1
        }

        guard let eocdPos = eocdOffset else {
            throw ZipValidationError.invalidArchive("Missing End of Central Directory record.")
        }

        let diskNumber = data.readUInt16LE(at: eocdPos + 4)
        let cdDisk = data.readUInt16LE(at: eocdPos + 6)
        let entriesOnDisk = data.readUInt16LE(at: eocdPos + 8)
        let totalEntries = data.readUInt16LE(at: eocdPos + 10)
        let cdSize = data.readUInt32LE(at: eocdPos + 12)
        let cdOffset = data.readUInt32LE(at: eocdPos + 16)

        guard diskNumber == 0, cdDisk == 0, entriesOnDisk == totalEntries else {
            throw ZipValidationError.invalidArchive("Multi-disk ZIP archives are not supported.")
        }
        guard totalEntries != 0xFFFF, cdSize != 0xFFFFFFFF, cdOffset != 0xFFFFFFFF else {
            throw ZipValidationError.invalidArchive("ZIP64 archives are not supported.")
        }

        let expectedCount = Int(totalEntries)
        if expectedCount > maxFiles {
            throw ZipValidationError.tooManyFiles(expectedCount, max: maxFiles)
        }

        let cdStart = Int(cdOffset)
        let cdEnd = cdStart + Int(cdSize)
        guard cdStart >= 0, cdEnd >= cdStart, cdEnd <= eocdPos else {
            throw ZipValidationError.invalidArchive("Central Directory bounds exceed archive size.")
        }

        func validateEntryPath(_ rawNameData: Data) throws -> String {
            if rawNameData.contains(0) {
                throw ZipValidationError.unsafePath("<NUL>")
            }
            guard let name = String(data: rawNameData, encoding: .utf8), !name.isEmpty else {
                throw ZipValidationError.unsafePath("<invalid-utf8>")
            }
            if name.hasPrefix("/") || name.hasPrefix("\\") {
                throw ZipValidationError.unsafePath(name)
            }
            let segments = name.split(whereSeparator: { $0 == "/" || $0 == "\\" })
            if segments.contains(where: { $0 == ".." }) {
                throw ZipValidationError.unsafePath(name)
            }
            return name
        }

        var cursor = cdStart
        var parsedEntries = 0
        var totalUncompressed: UInt64 = 0

        while parsedEntries < expectedCount {
            guard cursor + 46 <= cdEnd else {
                throw ZipValidationError.invalidArchive("Truncated Central Directory entry.")
            }
            guard data.readUInt32LE(at: cursor) == 0x02014b50 else {
                throw ZipValidationError.invalidArchive("Invalid Central Directory entry signature.")
            }

            let uncompressedSize = data.readUInt32LE(at: cursor + 24)
            let nameLen = Int(data.readUInt16LE(at: cursor + 28))
            let extraLen = Int(data.readUInt16LE(at: cursor + 30))
            let commentLen = Int(data.readUInt16LE(at: cursor + 32))
            let externalAttrs = data.readUInt32LE(at: cursor + 38)
            let localHeaderOffset = Int(data.readUInt32LE(at: cursor + 42))

            guard uncompressedSize != 0xFFFFFFFF else {
                throw ZipValidationError.exceedsMaxSize(UInt64(UInt32.max), max: maxTotalUncompressedBytes)
            }

            let nameStart = cursor + 46
            let nameEnd = nameStart + nameLen
            let entryEnd = nameEnd + extraLen + commentLen
            guard entryEnd <= cdEnd else {
                throw ZipValidationError.invalidArchive("Central Directory entry overflows directory bounds.")
            }

            let nameData = data.subdata(in: nameStart..<nameEnd)
            let entryName = try validateEntryPath(nameData)

            // Reject Unix symlinks (S_IFLNK = 0o120000), FIFOs (0o010000), devices (0o020000 / 0o060000), sockets (0o140000)
            let unixFileType = (externalAttrs >> 16) & 0o170000
            if unixFileType != 0 && unixFileType != 0o100000 && unixFileType != 0o040000 {
                throw ZipValidationError.unsupportedFileType(entryName)
            }

            // Cross-check Local File Header to prevent parser-differential Zip Slip
            guard localHeaderOffset >= 0, localHeaderOffset + 30 <= cdStart else {
                throw ZipValidationError.invalidArchive("Local header offset out of bounds for '\(entryName)'.")
            }
            guard data.readUInt32LE(at: localHeaderOffset) == 0x04034b50 else {
                throw ZipValidationError.invalidArchive("Invalid Local File Header signature for '\(entryName)'.")
            }
            let localNameLen = Int(data.readUInt16LE(at: localHeaderOffset + 26))
            let localNameStart = localHeaderOffset + 30
            let localNameEnd = localNameStart + localNameLen
            guard localNameEnd <= cdStart else {
                throw ZipValidationError.invalidArchive("Local File Header filename overflows bounds for '\(entryName)'.")
            }
            let localNameData = data.subdata(in: localNameStart..<localNameEnd)
            let localName = try validateEntryPath(localNameData)
            if localName != entryName {
                throw ZipValidationError.unsafePath(localName)
            }

            parsedEntries += 1
            if parsedEntries > maxFiles {
                throw ZipValidationError.tooManyFiles(parsedEntries, max: maxFiles)
            }

            let (nextTotal, overflow) = totalUncompressed.addingReportingOverflow(UInt64(uncompressedSize))
            if overflow || nextTotal > maxTotalUncompressedBytes {
                throw ZipValidationError.exceedsMaxSize(overflow ? UInt64.max : nextTotal, max: maxTotalUncompressedBytes)
            }
            totalUncompressed = nextTotal

            cursor = entryEnd
        }
    }

    /// Recursively checks whether a directory tree contains any symbolic link (without following symlinks).
    public static func containsSymlink(in rootDir: String) -> Bool {
        let fm = FileManager.default
        var stack: [String] = [rootDir]
        while let current = stack.popLast() {
            guard let items = try? fm.contentsOfDirectory(atPath: current) else { continue }
            for item in items {
                let full = (current as NSString).appendingPathComponent(item)
                if ShelfStore.isSymbolicLink(atPath: full) {
                    return true
                }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue {
                    stack.append(full)
                }
            }
        }
        return false
    }
    private struct SourceEntry {
        var relPath: String
        var data: Data
        var mtime: Date
    }

    public static func buildZipData(
        fromSources sources: [(dirPath: String, prefixDirName: String?)]
    ) -> (archive: Data, fileCount: Int) {
        var allFiles: [(entryPath: String, data: Data, mtime: Date)] = []
        var seenPaths = Set<String>()

        for src in sources {
            let collected = collectFiles(in: src.dirPath)
            for file in collected {
                let entryPath = src.prefixDirName.map { "\($0)/\(file.relPath)" } ?? file.relPath
                if seenPaths.contains(entryPath) { continue }
                seenPaths.insert(entryPath)
                allFiles.append((entryPath: entryPath, data: file.data, mtime: file.mtime))
            }
        }

        var localBuffer = Data()
        var centralBuffer = Data()
        var offset: UInt32 = 0

        for file in allFiles {
            let nameData = Data(file.entryPath.utf8)
            let uncompressedSize = UInt32(file.data.count)
            let crc = computeCRC32(file.data)
            let deflated = uncompressedSize > 0 ? deflateRaw(file.data) : nil
            let useDeflate = deflated != nil && deflated!.count < file.data.count
            let compressedData = useDeflate ? deflated! : file.data
            let method: UInt16 = useDeflate ? 8 : 0
            let (dosTime, dosDate) = toDosDateTime(file.mtime)

            var localHeader = Data()
            localHeader.appendUInt32LE(0x04034b50)
            localHeader.appendUInt16LE(20)
            localHeader.appendUInt16LE(0x0800)
            localHeader.appendUInt16LE(method)
            localHeader.appendUInt16LE(dosTime)
            localHeader.appendUInt16LE(dosDate)
            localHeader.appendUInt32LE(crc)
            localHeader.appendUInt32LE(UInt32(compressedData.count))
            localHeader.appendUInt32LE(uncompressedSize)
            localHeader.appendUInt16LE(UInt16(nameData.count))
            localHeader.appendUInt16LE(0)

            localBuffer.append(localHeader)
            localBuffer.append(nameData)
            localBuffer.append(compressedData)

            var centralHeader = Data()
            centralHeader.appendUInt32LE(0x02014b50)
            centralHeader.appendUInt16LE(20)
            centralHeader.appendUInt16LE(20)
            centralHeader.appendUInt16LE(0x0800)
            centralHeader.appendUInt16LE(method)
            centralHeader.appendUInt16LE(dosTime)
            centralHeader.appendUInt16LE(dosDate)
            centralHeader.appendUInt32LE(crc)
            centralHeader.appendUInt32LE(UInt32(compressedData.count))
            centralHeader.appendUInt32LE(uncompressedSize)
            centralHeader.appendUInt16LE(UInt16(nameData.count))
            centralHeader.appendUInt16LE(0)
            centralHeader.appendUInt16LE(0)
            centralHeader.appendUInt16LE(0)
            centralHeader.appendUInt16LE(0)
            centralHeader.appendUInt32LE(0)
            centralHeader.appendUInt32LE(offset)

            centralBuffer.append(centralHeader)
            centralBuffer.append(nameData)

            offset &+= UInt32(30 + nameData.count + compressedData.count)
        }

        var eocd = Data()
        eocd.appendUInt32LE(0x06054b50)
        eocd.appendUInt16LE(0)
        eocd.appendUInt16LE(0)
        eocd.appendUInt16LE(UInt16(allFiles.count))
        eocd.appendUInt16LE(UInt16(allFiles.count))
        eocd.appendUInt32LE(UInt32(centralBuffer.count))
        eocd.appendUInt32LE(offset)
        eocd.appendUInt16LE(0)

        var archive = Data(capacity: localBuffer.count + centralBuffer.count + eocd.count)
        archive.append(localBuffer)
        archive.append(centralBuffer)
        archive.append(eocd)
        return (archive, allFiles.count)
    }

    public static func writeDataAtomically(_ data: Data, to destPath: String) throws {
        let fm = FileManager.default
        let parent = (destPath as NSString).deletingLastPathComponent
        try fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
        let tmp = "\(destPath).tmp.\(UUID().uuidString)"
        try data.write(to: URL(fileURLWithPath: tmp))
        if fm.fileExists(atPath: destPath) {
            _ = try fm.replaceItemAt(URL(fileURLWithPath: destPath), withItemAt: URL(fileURLWithPath: tmp))
        } else {
            try fm.moveItem(atPath: tmp, toPath: destPath)
        }
    }

    public static func writeZip(
        fromDirectory sourceDir: String,
        to destZipPath: String,
        prefixDirName: String? = nil
    ) throws {
        let (archive, _) = buildZipData(fromSources: [(dirPath: sourceDir, prefixDirName: prefixDirName)])
        try writeDataAtomically(archive, to: destZipPath)
    }

    public static func renderPackInstallerScript(
        id: String,
        label: String,
        slugs: [String],
        fileCount: Int,
        zipData: Data
    ) -> String {
        let rawB64 = zipData.base64EncodedString()
        var wrappedLines: [String] = []
        var idx = rawB64.startIndex
        while idx < rawB64.endIndex {
            let nextIdx = rawB64.index(idx, offsetBy: 88, limitedBy: rawB64.endIndex) ?? rawB64.endIndex
            wrappedLines.append("    \"\(rawB64[idx..<nextIdx])\"")
            idx = nextIdx
        }
        let payloadLiteral = wrappedLines.isEmpty ? "\"\"" : "(\n\(wrappedLines.joined(separator: "\n"))\n)"
        let safeDocLabel = label.replacingOccurrences(of: "\"\"\"", with: "'''")
        let slugPreview = slugs.isEmpty ? id : slugs.joined(separator: ", ")

        let encoder = JSONEncoder()
        let idJSON = (try? String(data: encoder.encode(id), encoding: .utf8)) ?? "\"pack\""
        let labelJSON = (try? String(data: encoder.encode(label), encoding: .utf8)) ?? "\"Skill Pack\""
        let skillsJSON = (try? String(data: encoder.encode(slugs), encoding: .utf8)) ?? "[]"

        return """
        #!/usr/bin/env python3
        \"\"\"
        SkillShelf Portable Skill Pack Installer
        Pack: \(safeDocLabel) (\(slugs.count) skill\(slugs.count == 1 ? "" : "s"), \(fileCount) file\(fileCount == 1 ? "" : "s"))
        Skills: \(slugPreview)

        Run this script directly in any agent environment or cloud VM to unpack all skills
        (SKILL.md + scripts + references + assets) into ~/.claude/skills/<slug>/:

            python3 <path-to-this-file>

        Optional flags:
            --dest <dir>   Install into a custom skills directory (e.g. ~/.agents/skills)
            --list         Inspect included skill files without writing
        \"\"\"

        import base64
        import io
        import json
        import os
        import pathlib
        import sys
        import zipfile

        PACK_ID = \(idJSON)
        PACK_LABEL = \(labelJSON)
        SKILLS = \(skillsJSON)

        PAYLOAD_B64 = \(payloadLiteral)


        def main() -> int:
            args = sys.argv[1:]
            list_only = "--list" in args
            dest_arg = os.environ.get("SKILLS_DEST_DIR") or os.environ.get("CLAUDE_SKILLS_DIR", "~/.claude/skills")
            if "--dest" in args:
                idx = args.index("--dest")
                if idx + 1 < len(args):
                    dest_arg = args[idx + 1]

            dest_root = pathlib.Path(dest_arg).expanduser().resolve()
            raw_zip = base64.b64decode(PAYLOAD_B64)

            with zipfile.ZipFile(io.BytesIO(raw_zip), "r") as zf:
                members = [m for m in zf.infolist() if not m.is_dir()]
                if list_only:
                    print(json.dumps({
                        "pack": PACK_LABEL,
                        "skillCount": len(SKILLS),
                        "totalFiles": len(members),
                        "skills": SKILLS,
                        "files": [m.filename for m in members],
                    }, indent=2))
                    return 0

                dest_root.mkdir(parents=True, exist_ok=True)
                written = 0
                installed_slugs = set()

                for info in members:
                    rel = info.filename.lstrip("/").replace("\\\\", "/")
                    if not rel or rel.startswith("../") or "/../" in rel:
                        continue
                    target = (dest_root / rel).resolve()
                    if dest_root not in target.parents and target != dest_root:
                        continue
                    target.parent.mkdir(parents=True, exist_ok=True)
                    target.write_bytes(zf.read(info.filename))
                    parts = rel.split("/")
                    if parts:
                        installed_slugs.add(parts[0])
                    if (
                        rel.endswith(".sh")
                        or "/scripts/" in f"/{rel}"
                        or "/bin/" in f"/{rel}"
                    ):
                        try:
                            target.chmod(0o755)
                        except OSError:
                            pass
                    written += 1

            print(json.dumps({
                "installed": True,
                "pack": PACK_LABEL,
                "destDir": str(dest_root),
                "installedCount": len(installed_slugs),
                "totalFiles": written,
                "skills": sorted(installed_slugs),
            }, indent=2))
            return 0


        if __name__ == "__main__":
            raise SystemExit(main())

        """
    }

    public static func writePackInstaller(
        id: String,
        label: String,
        skillDirs: [(slug: String, dirPath: String)],
        to destPath: String
    ) throws -> (skillCount: Int, fileCount: Int, slugs: [String]) {
        let fm = FileManager.default
        var deduped: [(slug: String, dirPath: String)] = []
        var seen = Set<String>()
        for entry in skillDirs {
            guard !entry.slug.isEmpty, !seen.contains(entry.slug), fm.fileExists(atPath: entry.dirPath) else {
                continue
            }
            seen.insert(entry.slug)
            deduped.append(entry)
        }

        let sources = deduped.map { (dirPath: $0.dirPath, prefixDirName: Optional($0.slug)) }
        let (zipData, fileCount) = buildZipData(fromSources: sources)
        let slugs = deduped.map(\.slug)
        let script = renderPackInstallerScript(
            id: id,
            label: label,
            slugs: slugs,
            fileCount: fileCount,
            zipData: zipData
        )
        try writeDataAtomically(Data(script.utf8), to: destPath)
        return (slugs.count, fileCount, slugs)
    }

    private static func collectFiles(in rootDir: String) -> [SourceEntry] {
        let fm = FileManager.default
        var entries: [SourceEntry] = []
        var visitedDirs: Set<String> = [ShelfStore.resolveRealPath(rootDir)]

        func walk(_ current: String, relPrefix: String, depth: Int) {
            guard depth <= 8 else { return }
            guard let names = try? fm.contentsOfDirectory(atPath: current).sorted() else { return }
            for name in names {
                if HarnessCatalog.isAlwaysIgnoredEntry(name) { continue }
                let full = (current as NSString).appendingPathComponent(name)
                let rel = relPrefix.isEmpty ? name : "\(relPrefix)/\(name)"
                let resolved = ShelfStore.resolveRealPath(full)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: resolved, isDirectory: &isDir) else { continue }
                if isDir.boolValue {
                    if HarnessCatalog.isIgnoredDir(name) { continue }
                    guard !visitedDirs.contains(resolved) else { continue }
                    visitedDirs.insert(resolved)
                    walk(resolved, relPrefix: rel, depth: depth + 1)
                } else if let data = try? Data(contentsOf: URL(fileURLWithPath: resolved)) {
                    let mtime = (try? fm.attributesOfItem(atPath: resolved)[.modificationDate] as? Date) ?? Date()
                    entries.append(SourceEntry(relPath: rel, data: data, mtime: mtime))
                }
            }
        }

        walk(rootDir, relPrefix: "", depth: 0)
        return entries
    }

    private static func computeCRC32(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { rawBuf -> UInt32 in
            guard let base = rawBuf.bindMemory(to: Bytef.self).baseAddress else {
                return UInt32(zlib.crc32(0, nil, 0))
            }
            return UInt32(zlib.crc32(0, base, uInt(data.count)))
        }
    }

    private static func deflateRaw(_ data: Data) -> Data? {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { return nil }
        defer { deflateEnd(&stream) }

        let bound = Int(deflateBound(&stream, uLong(data.count)))
        var out = Data(count: max(bound, 64))

        let status: Int32 = data.withUnsafeBytes { srcRaw in
            out.withUnsafeMutableBytes { dstRaw in
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: srcRaw.bindMemory(to: Bytef.self).baseAddress)
                stream.avail_in = uInt(data.count)
                stream.next_out = dstRaw.bindMemory(to: Bytef.self).baseAddress
                stream.avail_out = uInt(dstRaw.count)
                return deflate(&stream, Z_FINISH)
            }
        }

        guard status == Z_STREAM_END else { return nil }
        out.count = Int(stream.total_out)
        return out
    }

    private static func toDosDateTime(_ date: Date) -> (UInt16, UInt16) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = UInt16(max(1980, min(2107, comps.year ?? 2026)))
        let month = UInt16(comps.month ?? 1)
        let day = UInt16(comps.day ?? 1)
        let hour = UInt16(comps.hour ?? 0)
        let minute = UInt16(comps.minute ?? 0)
        let second = UInt16((comps.second ?? 0) / 2)

        let dosTime = ((hour & 0x1f) << 11) | ((minute & 0x3f) << 5) | (second & 0x1f)
        let dosDate = (((year - 1980) & 0x7f) << 9) | ((month & 0x0f) << 5) | (day & 0x1f)
        return (dosTime, dosDate)
    }
}

private extension Data {
    mutating func appendUInt16LE(_ value: UInt16) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }

    func readUInt16LE(at offset: Int) -> UInt16 {
        let b0 = UInt16(self[startIndex + offset])
        let b1 = UInt16(self[startIndex + offset + 1])
        return b0 | (b1 << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        let b0 = UInt32(self[startIndex + offset])
        let b1 = UInt32(self[startIndex + offset + 1])
        let b2 = UInt32(self[startIndex + offset + 2])
        let b3 = UInt32(self[startIndex + offset + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}
