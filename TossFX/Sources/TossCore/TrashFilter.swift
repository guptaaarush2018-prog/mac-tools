import CoreServices
import Foundation

/// One file system event, as FSEvents reports it.
public struct FileChange: Sendable {
    public let path: String
    public let flags: FSEventStreamEventFlags
    public let inode: UInt64

    public init(path: String, flags: FSEventStreamEventFlags, inode: UInt64) {
        self.path = path
        self.flags = flags
        self.inode = inode
    }
}

/// Picks out items that were just thrown away from the stream of changes in the
/// Trash folders. FSEvents repeats itself and reports a move the same way in both
/// directions, so this checks what is really there and remembers what it has seen.
public struct TrashFilter {
    private let roots: Set<String>
    private var seen: Set<UInt64> = []
    private var leftAt: [UInt64: TimeInterval] = [:]
    /// An item that vanishes and is back this soon was renamed inside the Trash.
    private static let renameWindow: TimeInterval = 1
    private static let interesting = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved)

    public init(roots: [String]) { self.roots = Set(roots) }

    /// Returns paths of newly trashed items. `inodeAt` gives the inode at a path, or
    /// nil if nothing is there.
    public mutating func newItems(in changes: [FileChange], now: TimeInterval, inodeAt: (String) -> UInt64?) -> [String] {
        leftAt = leftAt.filter { now - $0.value < Self.renameWindow }
        var arrived: [FileChange] = []
        for change in changes where change.flags & Self.interesting != 0 && isTrashedItem(change.path) {
            if inodeAt(change.path) == change.inode {
                arrived.append(change)
            } else {
                seen.remove(change.inode)
                leftAt[change.inode] = now
            }
        }
        // Departures first: a rename's two halves can come in either order.
        return arrived.compactMap { change in
            guard seen.insert(change.inode).inserted, leftAt[change.inode] == nil else { return nil }
            return change.path
        }
    }

    /// Only things directly inside a Trash folder, not the contents of trashed folders.
    private func isTrashedItem(_ path: String) -> Bool {
        let path = path as NSString
        return roots.contains(path.deletingLastPathComponent) && ![".DS_Store", ".localized"].contains(path.lastPathComponent)
    }
}
