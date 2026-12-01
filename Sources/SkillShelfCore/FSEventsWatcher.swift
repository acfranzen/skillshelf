import Foundation
import CoreServices

public final class FSEventsWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.skillemetry.skillshelf.fsevents", qos: .utility)
    private var streamRef: FSEventStreamRef?
    private var watchedPaths: [String] = []
    private var debounceWorkItem: DispatchWorkItem?
    private var suppressUntil: Date = .distantPast
    private let onChanged: @Sendable ([String]) -> Void

    public init(onChanged: @escaping @Sendable ([String]) -> Void) {
        self.onChanged = onChanged
    }

    deinit {
        stopSync()
    }

    public func suppressNextEvents(for seconds: TimeInterval = 1.6) {
        queue.async { [weak self] in
            self?.suppressUntil = Date().addingTimeInterval(seconds)
        }
    }

    private static let ignoredEventDirs: Set<String> = [
        "brain", ".system_generated", "logs", "tasks", "transcripts",
        "conversations", "history", "chat-history", "sessions",
        "projects", "node_modules", ".git", ".next", ".cache", "cache",
        "caches", "cacheddata", "code cache", "gpucache", "dawncache",
        "blob_storage", ".tempmediastorage", ".user_uploaded",
        ".claude-worktrees", "worktrees", ".skillemetry"
    ]

    private static let ignoredEventExtensions: Set<String> = [
        "sqlite", "sqlite-wal", "sqlite-shm", "db", "db-wal", "db-shm",
        "jsonl", "log", "lock", "pb", "tmp", "swp", "swo", "bak"
    ]

    public static func isMeaningfulEventPath(_ path: String) -> Bool {
        guard !path.isEmpty else { return false }
        if path.contains("/.skillemetry/") || path.hasSuffix("/.skillemetry") || path.contains(".tmp.") {
            return false
        }

        let nsPath = path as NSString
        let fileName = nsPath.lastPathComponent.lowercased()
        if fileName == ".ds_store" || fileName.hasPrefix("._") {
            return false
        }
        let ext = nsPath.pathExtension.lowercased()
        if !ext.isEmpty && ignoredEventExtensions.contains(ext) {
            return false
        }

        for component in nsPath.pathComponents where component != "/" && component != "." {
            if ignoredEventDirs.contains(component.lowercased()) {
                return false
            }
        }
        return true
    }

    public func watch(paths: [String], home: String? = nil) {
        let resolvedHome = PathUtils.homeDirectory(override: home)
        let validPaths = Array(
            Set(
                paths
                    .map { PathUtils.expandTilde($0, home: resolvedHome) }
                    .filter { path in
                        guard Self.isMeaningfulEventPath(path) else { return false }
                        var isDir: ObjCBool = false
                        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
                    }
            )
        ).sorted()

        queue.async { [weak self] in
            guard let self else { return }
            if validPaths == self.watchedPaths, self.streamRef != nil {
                return
            }
            self.teardownStreamOnQueue()
            guard !validPaths.isEmpty else { return }
            self.watchedPaths = validPaths

            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(self).toOpaque(),
                retain: nil,
                release: nil,
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPathsPtr, _, _ in
                guard let info = clientCallBackInfo else { return }
                let watcher = Unmanaged<FSEventsWatcher>.fromOpaque(info).takeUnretainedValue()
                let cfArray = Unmanaged<CFArray>.fromOpaque(eventPathsPtr).takeUnretainedValue()
                let paths = (cfArray as? [String]) ?? []
                watcher.handleRawEvents(paths.prefix(numEvents).map { $0 })
            }

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagUseCFTypes |
                kFSEventStreamCreateFlagFileEvents |
                kFSEventStreamCreateFlagNoDefer
            )

            guard let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                validPaths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.35,
                flags
            ) else {
                return
            }

            self.streamRef = stream
            FSEventStreamSetDispatchQueue(stream, self.queue)
            FSEventStreamStart(stream)
        }
    }

    public func stop() {
        queue.async { [weak self] in
            self?.teardownStreamOnQueue()
        }
    }

    private func stopSync() {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
    }

    private func teardownStreamOnQueue() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        stopSync()
        watchedPaths = []
    }

    private func handleRawEvents(_ rawPaths: [String]) {
        guard Date() >= suppressUntil else { return }
        let meaningful = rawPaths.filter { Self.isMeaningfulEventPath($0) }
        guard !meaningful.isEmpty else { return }

        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, Date() >= self.suppressUntil else { return }
            self.onChanged(meaningful)
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + 0.75, execute: work)
    }
}
