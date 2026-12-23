import Foundation
import CoreGraphics

final class Player {
    private(set) var isPlaying = false
    private var stopRequested = false
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "MacTask.Player", qos: .userInteractive)

    var speed: Double = 1.0
    /// 0 means loop until stopped.
    var repeats: Int = 1
    var gapBetweenLoops: Double = 0.25
    var restoreCursorWhenDone = true
    /// Send events to the apps they were recorded in, leaving the cursor and focus alone.
    var inBackground = false
    /// True while a background playback is running, whatever the setting is now.
    private(set) var isPlayingInBackground = false
    /// Steps the last background playback couldn't do. Main thread only.
    private(set) var issues: [String: Int] = [:]

    /// (currentLoop, totalLoops, fractionThroughThisLoop) on the playback thread.
    var onProgress: ((Int, Int, Double) -> Void)?
    var onFinished: (() -> Void)?

    func play(_ macro: Macro) {
        guard !macro.isEmpty else { return }
        let background = inBackground
        issues = [:]
        lock.withLock { isPlaying = true; isPlayingInBackground = background; stopRequested = false }

        let speed = max(self.speed, 0.05)
        let repeats = self.repeats
        let gap = self.gapBetweenLoops
        let restore = self.restoreCursorWhenDone
        let origin = CGEvent(source: nil)?.location

        queue.async { [weak self] in
            guard let self else { return }
            var loop = 0
            let duration = max(macro.duration, 0.0001)
            let session = background ? BackgroundSession() : nil

            while !self.shouldStop && (repeats == 0 || loop < repeats) {
                loop += 1
                let base = CFAbsoluteTimeGetCurrent()

                for e in macro.events {
                    if self.shouldStop { break }
                    let target = base + (e.t / speed)
                    let now = CFAbsoluteTimeGetCurrent()
                    if target > now { Thread.sleep(forTimeInterval: target - now) }
                    if self.shouldStop { break }
                    if let session { session.perform(e) } else { Player.post(e) }
                    self.onProgress?(loop, repeats, e.t / duration)
                }

                session?.finish()
                if self.shouldStop { break }
                if repeats == 0 || loop < repeats { Thread.sleep(forTimeInterval: gap) }
            }

            if session == nil, restore, let origin {
                if let mv = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved,
                                    mouseCursorPosition: origin, mouseButton: .left) {
                    mv.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
                    mv.post(tap: .cghidEventTap)
                }
            }
            if session == nil { Player.releaseAllModifiers() }

            self.lock.withLock { self.isPlaying = false; self.isPlayingInBackground = false; self.stopRequested = false }
            let issues = session?.issues ?? [:]
            DispatchQueue.main.async { self.issues = issues; self.onFinished?() }
        }
    }

    func clearIssues() { issues = [:] }

    func stop() { lock.withLock { stopRequested = true } }

    private var shouldStop: Bool { lock.withLock { stopRequested } }

    private static func post(_ e: RecordedEvent) {
        guard let ev = e.cgEvent else { return }
        // Tag it so our own recorder ignores it.
        ev.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
        ev.post(tap: .cghidEventTap)
    }

    /// Belt-and-braces cleanup: make sure playback never leaves a modifier latched.
    private static func releaseAllModifiers() {
        guard let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false),
              let t = CGEventType(rawValue: 12) else { return }
        e.type = t
        e.flags = []
        e.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
        e.post(tap: .cghidEventTap)
    }
}
