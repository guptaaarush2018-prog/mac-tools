import CoreServices
import Foundation
import TossCore

/// Watches the Trash folders. Needs no permissions: macOS refuses to open or list
/// the Trash without Full Disk Access, but still reports changes in it.
@MainActor
final class TrashWatcher {
    /// iCloud Drive, which can include Desktop and Documents, has its own Trash.
    static let folders = [".Trash", "Library/Mobile Documents/.Trash"].map { NSHomeDirectory() + "/" + $0 }

    private let onTrashed: ([String]) -> Void
    private var stream: FSEventStreamRef?
    private var filter = TrashFilter(roots: folders)

    init(onTrashed: @escaping ([String]) -> Void) { self.onTrashed = onTrashed }

    func start() {
        guard stream == nil else { return }
        filter = TrashFilter(roots: Self.folders)
        // The app model owns the watcher for the life of the app, so unretained is safe.
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagUseExtendedData
        guard let stream = FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
            let entries = unsafeBitCast(paths, to: NSArray.self)
            let changes = (0..<count).compactMap { i -> FileChange? in
                guard let entry = entries[i] as? [String: Any],
                      let path = entry[kFSEventStreamEventExtendedDataPathKey] as? String,
                      let inode = entry[kFSEventStreamEventExtendedFileIDKey] as? NSNumber else { return nil }
                return FileChange(path: path, flags: flags[i], inode: inode.uint64Value)
            }
            let watcher = Unmanaged<TrashWatcher>.fromOpaque(info!).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.handle(changes) }
        }, &context, Self.folders as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05,
           FSEventStreamCreateFlags(flags)) else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func handle(_ changes: [FileChange]) {
        let items = filter.newItems(in: changes, now: ProcessInfo.processInfo.systemUptime) { path in
            var info = stat()
            return lstat(path, &info) == 0 ? UInt64(info.st_ino) : nil
        }
        if !items.isEmpty { onTrashed(items) }
    }
}
