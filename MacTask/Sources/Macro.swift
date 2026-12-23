import Foundation
import CoreGraphics

/// One captured input event: a serialized CGEvent plus the time it happened,
/// measured in seconds from the start of the recording.
struct RecordedEvent: Codable {
    var t: Double
    var type: UInt32
    var data: Data
    /// Where the event was aimed, for background playback. Older recordings lack it.
    var target: EventTarget? = nil

    var cgEvent: CGEvent? {
        CGEvent(withDataAllocator: kCFAllocatorDefault, data: data as CFData)
    }
}

/// A recording: an ordered list of events plus a little metadata.
struct Macro: Codable {
    var name: String = "Untitled"
    var created: Date = Date()
    var events: [RecordedEvent] = []

    var duration: Double { events.last?.t ?? 0 }
    var isEmpty: Bool { events.isEmpty }
    var canPlayInBackground: Bool { events.contains { $0.target != nil } }

    /// Counts by broad category, for the menu's stats line.
    var summary: String {
        var keys = 0, clicks = 0, moves = 0, scrolls = 0, gestures = 0
        for e in events {
            switch e.type {
            case 10, 11, 12: keys += 1
            case 1, 2, 3, 4, 25, 26: clicks += 1
            case 5, 6, 7, 27: moves += 1
            case 22: scrolls += 1
            default: gestures += 1
            }
        }
        var parts: [String] = []
        if keys > 0 { parts.append("\(keys) key") }
        if clicks > 0 { parts.append("\(clicks) click") }
        if moves > 0 { parts.append("\(moves) move") }
        if scrolls > 0 { parts.append("\(scrolls) scroll") }
        if gestures > 0 { parts.append("\(gestures) gesture") }
        return parts.isEmpty ? "empty" : parts.joined(separator: ", ")
    }

    func write(to url: URL) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(self).write(to: url, options: .atomic)
    }

    static func read(from url: URL) throws -> Macro {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(Macro.self, from: Data(contentsOf: url))
    }
}

enum Paths {
    static var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("MacTask", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// Where the most recent recording is auto-saved so it survives a relaunch.
    static var lastMacro: URL { supportDir.appendingPathComponent("last.mactask") }
}
