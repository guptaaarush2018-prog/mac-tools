import Cocoa
import CoreGraphics

/// Watches every key press and runs the command bound to it.
///
/// The tap lives on its own high-priority thread and run loop. macOS disables a
/// tap whose callback is slow — so the callback only ever does table lookups, and
/// commands are launched on a background queue.
final class Binder {
    private(set) var config = Config()
    private(set) var pending: [Step] = []
    private(set) var lastRun: String = ""
    var onChange: (() -> Void)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var pendingDeadline: DispatchWorkItem?
    private let lock = NSLock()

    var isRunning: Bool { tap != nil }

    // MARK: - Config

    func load() {
        let fresh = Config.loadOrCreate()
        lock.lock()
        config = fresh
        pending = []
        lock.unlock()
        onChange?()
    }

    // MARK: - Tap lifecycle

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask: CGEventMask = 1 << CGEventType.keyDown.rawValue
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<Binder>.fromOpaque(refcon).takeUnretainedValue()
                return me.dispatch(type: type, event: event)
            },
            userInfo: refcon
        ) else { return false }

        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        let t = Thread { [weak self] in
            guard let self, let source = self.source else { return }
            self.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            while !Thread.current.isCancelled {
                CFRunLoopRunInMode(.defaultMode, 0.25, false)
            }
        }
        t.name = "Chord.Tap"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        return true
    }

    func stop() {
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false) }
        thread?.cancel()
        if let rl = runLoop { CFRunLoopWakeUp(rl) }
        thread = nil; runLoop = nil; source = nil; tap = nil
    }

    // MARK: - Matching

    private func dispatch(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables a tap that is too slow, and when the user changes
        // input settings. Re-arm rather than silently going deaf.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        let flags = event.flags
        return handle(code: code, flags: flags) ? nil
                                                : Unmanaged.passUnretained(event)
    }

    /// Returns true if the event should be swallowed. Runs on the tap thread.
    private func handle(code: Int64, flags: CGEventFlags) -> Bool {
        lock.lock()
        let bindings = config.bindings
        let timeout = config.chordTimeout
        var sequence = pending
        lock.unlock()

        // Escape always abandons a half-typed chord, and is swallowed doing it so
        // the key does not also reach whatever is in front.
        if !sequence.isEmpty && code == 53 && Mods.from(flags).intersection(.exclusive) == [] {
            setPending([], timeout: 0)
            return true
        }

        let depth = sequence.count
        let candidates = bindings.filter { binding in
            binding.steps.count > depth
                && zip(binding.steps, sequence).allSatisfy { $0 == $1 }
                && binding.steps[depth].matches(code: code, flags: flags)
        }
        guard !candidates.isEmpty else {
            if sequence.isEmpty { return false }
            // Mid-chord and nothing matches: drop the chord and eat the key, so a
            // mistyped second press cannot leak a stray character into a document.
            setPending([], timeout: 0)
            note("no such chord")
            NSSound.beep()
            return true
        }
        // Longest-prefix has already been ruled out by Config.flagShadowed, so a
        // complete match here is unambiguous.
        if let done = candidates.first(where: { $0.steps.count == depth + 1 }) {
            setPending([], timeout: 0)
            run(done)
            return true
        }
        sequence.append(candidates[0].steps[depth])
        setPending(sequence, timeout: timeout)
        return true
    }

    private func setPending(_ steps: [Step], timeout: TimeInterval) {
        lock.lock()
        pending = steps
        lock.unlock()
        pendingDeadline?.cancel()
        pendingDeadline = nil
        if !steps.isEmpty && timeout > 0 {
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock(); self.pending = []; self.lock.unlock()
                self.note("chord timed out")
                DispatchQueue.main.async { self.onChange?() }
            }
            pendingDeadline = item
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
        }
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }

    // MARK: - Running

    private func run(_ binding: Binding) {
        note("running \(binding.display)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/sh")
            task.arguments = ["-c", binding.command]
            task.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            let errPipe = Pipe()
            task.standardError = errPipe
            task.standardOutput = FileHandle.nullDevice
            do {
                try task.run()
            } catch {
                self?.note("\(binding.display): \(error.localizedDescription)")
                return
            }
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            guard task.terminationStatus != 0 else {
                self?.note("\(binding.display) ✓")
                return
            }
            let message = String(data: errData, encoding: .utf8)?
                .split(separator: "\n").first.map(String.init) ?? ""
            self?.note("\(binding.display) exited \(task.terminationStatus)"
                       + (message.isEmpty ? "" : ": \(message)"))
        }
    }

    private func note(_ text: String) {
        lock.lock()
        lastRun = text
        lock.unlock()
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }
}
