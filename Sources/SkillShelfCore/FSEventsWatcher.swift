import Foundation
import CoreServices

public final class FSEventsWatcher: @unchecked Sendable {
    private final class CallbackContext: @unchecked Sendable {
        weak var watcher: FSEventsWatcher?
        init(_ watcher: FSEventsWatcher) {
            self.watcher = watcher
        }
    }

    private final class StreamState: @unchecked Sendable {
        var streamRef: FSEventStreamRef?
        var watchedPaths: [String] = []
        var debounceWorkItem: DispatchWorkItem?
        var suppressUntil: Date = .distantPast

        func teardown() {
            debounceWorkItem?.cancel()
            debounceWorkItem = nil
            if let stream = streamRef {
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                streamRef = nil
            }
            watchedPaths = []
        }
    }

    private static let queueSpecificKey = DispatchSpecificKey<UInt8>()
    private let queue = DispatchQueue(label: "com.skillemetry.skillshelf.fsevents", qos: .utility)
    private let state = StreamState()
    private let onChanged: @Sendable ([String]) -> Void

    public init(onChanged: @escaping @Sendable ([String]) -> Void) {
        self.onChanged = onChanged
        self.queue.setSpecific(key: Self.queueSpecificKey, value: 1)
    }

    deinit {
        let stateToStop = state
        if DispatchQueue.getSpecific(key: Self.queueSpecificKey) != nil {
            stateToStop.teardown()
        } else {
            queue.sync {
                stateToStop.teardown()
            }
        }
    }

    public func suppressNextEvents(for seconds: TimeInterval = 1.6) {
        let stateRef = state
        queue.async {
            stateRef.suppressUntil = Date().addingTimeInterval(seconds)
        }
    }

    private static let ignoredEventDirs: Set<String> = [
        "brain", ".system_generated", "logs", "tasks", "transcripts",
        "conversations", "history", "chat-history", "sessions",
        "node_modules", ".git", ".next", ".cache", "cache",
        "caches", "cacheddata", "code cache", "gpucache", "dawncache",
        "blob_storage", ".tempmediastorage", ".user_uploaded",
        ".claude-worktrees", "worktrees", ".skillemetry"
    ]

    private static let ignoredEventExtensions: Set<String> = [
        "sqlite", "sqlite-wal", "sqlite-shm", "db", "db-wal", "db-shm",
        "jsonl", "log", "lock", "pb", "tmp", "swp", "swo", "bak"
    ]

    public static func isMeaningfulEventPath(_ path: String) -> Bool {
        isMeaningfulEventPath(path, relativeTo: [])
    }

    public static func isMeaningfulEventPath(_ path: String, relativeTo watchedRoots: [String]) -> Bool {
        guard !path.isEmpty else { return false }
        let lowerPath = path.lowercased()
        if lowerPath.contains("/.skillemetry/") || lowerPath.hasSuffix("/.skillemetry") || lowerPath.contains(".tmp.") {
            return false
        }
        if lowerPath.contains("/.claude/projects/") || lowerPath.hasSuffix("/.claude/projects") {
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

        let pathToInspect: String = {
            guard !watchedRoots.isEmpty else { return path }
            let normalizedEvent = URL(fileURLWithPath: path).standardizedFileURL.path
            var bestMatchLength = 0
            var relativeRemainder: String?
            for root in watchedRoots {
                let candidates = [
                    URL(fileURLWithPath: root).standardizedFileURL.path,
                    ShelfStore.resolveRealPath(root)
                ]
                for candidate in candidates {
                    if normalizedEvent == candidate {
                        return ""
                    }
                    let prefix = candidate.hasSuffix("/") ? candidate : candidate + "/"
                    if normalizedEvent.hasPrefix(prefix), prefix.count > bestMatchLength {
                        bestMatchLength = prefix.count
                        relativeRemainder = String(normalizedEvent.dropFirst(prefix.count))
                    }
                }
            }
            return relativeRemainder ?? path
        }()

        if pathToInspect.isEmpty {
            return true
        }

        for component in (pathToInspect as NSString).pathComponents where component != "/" && component != "." {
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
            if validPaths == self.state.watchedPaths, self.state.streamRef != nil {
                return
            }
            self.state.teardown()
            guard !validPaths.isEmpty else { return }
            self.state.watchedPaths = validPaths

            let callbackBox = CallbackContext(self)
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(callbackBox).toOpaque(),
                retain: { info in
                    guard let info else { return nil }
                    return UnsafeRawPointer(Unmanaged<CallbackContext>.fromOpaque(info).retain().toOpaque())
                },
                release: { info in
                    guard let info else { return }
                    Unmanaged<CallbackContext>.fromOpaque(info).release()
                },
                copyDescription: nil
            )

            let callback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPathsPtr, _, _ in
                guard let info = clientCallBackInfo else { return }
                let box = Unmanaged<CallbackContext>.fromOpaque(info).takeUnretainedValue()
                guard let watcher = box.watcher else { return }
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
                self.state.watchedPaths = []
                return
            }

            self.state.streamRef = stream
            FSEventStreamSetDispatchQueue(stream, self.queue)
            FSEventStreamStart(stream)
        }
    }

    public func stop() {
        let stateRef = state
        queue.async {
            stateRef.teardown()
        }
    }

    private func handleRawEvents(_ rawPaths: [String]) {
        guard Date() >= state.suppressUntil else { return }
        let roots = state.watchedPaths
        let meaningful = rawPaths.filter { Self.isMeaningfulEventPath($0, relativeTo: roots) }
        guard !meaningful.isEmpty else { return }

        state.debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, Date() >= self.state.suppressUntil else { return }
            self.onChanged(meaningful)
        }
        state.debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + 0.75, execute: work)
    }
}
