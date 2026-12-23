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

    /// Looking up what an event was aimed at means asking other apps, which is too slow
    /// for the tap thread. Results are kept by event index and merged in `finish`.
    private let targetQueue = DispatchQueue(label: "MacTask.Targets", qos: .userInteractive)
    private var targets: [Int: EventTarget] = [:]
    private var generation = 0
    private var lastScrollTime: CFAbsoluteTime = 0
    private var lastDown: (index: Int, point: CGPoint)?
    private var ownMenuOpen = false

    /// Called on the tap thread whenever the event count changes.
    var onProgress: ((Int, Double) -> Void)?

    var count: Int { lock.withLock { buffer.count } }

    func start() {
        AX.setTimeout(0.25)
        lock.withLock {
            buffer.removeAll(keepingCapacity: true)
            startTime = CFAbsoluteTimeGetCurrent()
            lastMoveTime = 0
            lastScrollTime = 0
            lastDown = nil
            ownMenuOpen = false
            targets = [:]
            generation += 1
            isRecording = true
        }
    }

    /// Ends the recording and returns it, trimmed of any trailing dead time.
    func finish(name: String) -> Macro {
        lock.withLock { isRecording = false }
        targetQueue.sync {}   // let the last lookups land
        return lock.withLock {
            for (i, t) in targets where i < buffer.count { buffer[i].target = t }
            targets = [:]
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
        resolveTarget(index: n - 1, type: type, point: event.location, now: now)
        lock.unlock()
        onProgress?(n, d)
    }

    /// MacTask's own menu opening or closing mid-recording, usually to stop it. Those
    /// clicks aren't part of the macro as far as background playback is concerned.
    func ownMenu(open: Bool) {
        lock.withLock {
            guard isRecording else { return }
            ownMenuOpen = open
            guard open, let down = lastDown else { return }
            let gen = generation
            // Queued behind the lookup for that click, so this wins.
            targetQueue.async { [weak self] in self?.store(Recorder.ownTarget, at: down.index, generation: gen) }
        }
    }

    private static var ownTarget: EventTarget {
        EventTarget(bundleID: Bundle.main.bundleIdentifier ?? "MacTask", appName: "MacTask")
    }

    private func store(_ t: EventTarget?, at index: Int, generation gen: Int) {
        lock.withLock { if gen == generation, let t { targets[index] = t } }
    }

    /// Call with `lock` held.
    private func resolveTarget(index: Int, type: UInt32, point: CGPoint, now: CFAbsoluteTime) {
        var byPoint = true
        switch type {
        case 1, 3, 25: lastDown = (index, point)
        case 2:
            // Only a press-drag-release, which may have ended on a menu item.
            guard let d = lastDown, hypot(d.point.x - point.x, d.point.y - point.y) > 4 else { return }
        case 22:
            defer { lastScrollTime = now }
            guard now - lastScrollTime > 0.3 else { return }
        case 10, 12: byPoint = false
        default: return
        }
        let gen = generation
        if ownMenuOpen {
            targetQueue.async { [weak self] in self?.store(Recorder.ownTarget, at: index, generation: gen) }
            return
        }
        targetQueue.async { [weak self] in
            let t = byPoint ? TargetResolver.at(point) : TargetResolver.focusedApp()
            self?.store(t, at: index, generation: gen)
        }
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
