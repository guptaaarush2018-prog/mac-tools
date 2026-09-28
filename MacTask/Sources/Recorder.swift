import Foundation
import CoreGraphics

/// Stamped into every event MacTask posts, so the tap can tell a replayed event
/// apart from a real one and never record its own playback.
let kMacTaskMagic: Int64 = 0x4D_41_43_54_41_53_4B  // "MACTASK"

final class Recorder {
    private(set) var isRecording = false
    private var startTime: CFAbsoluteTime = 0
    private var buffer: [RecordedEvent] = []
    private let lock = NSLock()

    /// Mouse movement is by far the highest-volume input; recording it is optional
    /// and rate-limited so a long macro doesn't balloon into hundreds of thousands
    /// of events.
    var captureMouseMoves = true
    var moveSampleHz: Double = 120
    private var lastMoveTime: CFAbsoluteTime = 0

    /// Called on the tap thread whenever the event count changes.
    var onProgress: ((Int, Double) -> Void)?

    var count: Int { lock.withLock { buffer.count } }

    func start() {
        lock.withLock {
            buffer.removeAll(keepingCapacity: true)
            startTime = CFAbsoluteTimeGetCurrent()
            lastMoveTime = 0
            isRecording = true
        }
    }

    /// Ends the recording and returns it, trimmed of any trailing dead time.
    func finish(name: String) -> Macro {
        lock.withLock {
            isRecording = false
            var m = Macro(name: name, created: Date(), events: buffer)
            // Any modifier still held when recording stopped would stay stuck down on
            // replay, so release it at the end of the macro.
            m.events.append(contentsOf: Recorder.releaseHeldModifiers(after: m.duration))
            buffer.removeAll(keepingCapacity: false)
            return m
        }
    }

    func cancel() {
        lock.withLock { isRecording = false; buffer.removeAll(keepingCapacity: false) }
    }

    /// Feed from the event tap. Returns quickly; does no allocation-heavy work
    /// beyond serializing the event.
    func capture(type: UInt32, event: CGEvent) {
        guard isRecording else { return }
        // Never record our own replayed events.
        guard event.getIntegerValueField(.eventSourceUserData) != kMacTaskMagic else { return }

        let now = CFAbsoluteTimeGetCurrent()

        let isMove = (type == 5 || type == 6 || type == 7 || type == 27)
        if isMove {
            guard captureMouseMoves else { return }
            let minGap = 1.0 / max(moveSampleHz, 1)
            if now - lastMoveTime < minGap { return }
            lastMoveTime = now
        }

        guard let copy = event.copy(), let data = copy.data else { return }
        let rec = RecordedEvent(t: now - startTime, type: type, data: data as Data)

        lock.lock()
        buffer.append(rec)
        let n = buffer.count
        let d = rec.t
        lock.unlock()
        onProgress?(n, d)
    }

    /// A synthetic flagsChanged that clears every modifier, appended to the tail of a
    /// recording so replay can't leave Command or Shift latched down.
    private static func releaseHeldModifiers(after t: Double) -> [RecordedEvent] {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) else { return [] }
        e.type = CGEventType(rawValue: 12)!   // flagsChanged
        e.flags = []
        guard let data = e.data else { return [] }
        return [RecordedEvent(t: t + 0.01, type: 12, data: data as Data)]
    }
}

extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
