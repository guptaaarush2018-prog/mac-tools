import CoreServices
import Testing
@testable import TossCore

private let trash = "/Users/me/.Trash"
private let cloud = "/Users/me/Library/Mobile Documents/.Trash"
private let renamed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed)
private let removed = FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved)
private let modified = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)

@Suite struct TrashFilterTests {
    var filter = TrashFilter(roots: [trash, cloud])

    /// Feeds changes in while `files` (path to inode) is what is on disk.
    mutating func feed(_ changes: [(String, UInt64)], flags: FSEventStreamEventFlags = renamed,
                       at now: Double = 0, disk files: [String: UInt64]) -> [String] {
        filter.newItems(in: changes.map { FileChange(path: $0.0, flags: flags, inode: $0.1) }, now: now) { files[$0] }
    }

    @Test mutating func arrivalCountsOnceDespiteRepeats() {
        let a = trash + "/a.txt", b = cloud + "/b.txt"
        #expect(feed([(a, 1), (b, 2), (b, 2)], disk: [a: 1, b: 2]) == [a, b])
        #expect(feed([(a, 1), (b, 2)], at: 3, disk: [a: 1, b: 2]).isEmpty)
    }

    @Test mutating func ignoresUnrelatedChanges() {
        let store = trash + "/.DS_Store", nested = trash + "/folder/x", elsewhere = "/Users/me/y", a = trash + "/a"
        #expect(feed([(store, 1), (nested, 2), (elsewhere, 3)], disk: [store: 1, nested: 2, elsewhere: 3]).isEmpty)
        #expect(feed([(a, 4)], flags: modified, disk: [a: 4]).isEmpty)
    }

    @Test mutating func putBackAndEmptyAreSilent() {
        #expect(feed([(trash + "/old", 9)], disk: [:]).isEmpty)
        #expect(feed([(trash + "/old2", 10)], flags: removed, disk: [:]).isEmpty)
    }

    @Test mutating func trashingAgainAfterPutBackCounts() {
        let a = trash + "/a"
        #expect(feed([(a, 1)], disk: [a: 1]) == [a])
        #expect(feed([(a, 1)], at: 5, disk: [:]).isEmpty)
        #expect(feed([(a, 1)], at: 10, disk: [a: 1]) == [a])
    }

    @Test(arguments: [false, true]) mutating func renameInsideTrashIsSilent(newNameFirst: Bool) {
        let old = trash + "/old", new = trash + "/new"
        let pair: [(String, UInt64)] = [(old, 5), (new, 5)]
        #expect(feed(newNameFirst ? pair.reversed() : pair, disk: [new: 5]).isEmpty)
    }

    @Test mutating func differentFileWithSameNameCounts() {
        let a = trash + "/a"
        #expect(feed([(a, 1)], disk: [a: 1]) == [a])
        #expect(feed([(a, 1)], flags: removed, at: 5, disk: [:]).isEmpty)
        #expect(feed([(a, 2)], at: 9, disk: [a: 2]) == [a])
    }
}
