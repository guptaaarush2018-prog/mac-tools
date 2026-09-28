import Foundation
import CoreGraphics

/// Raw CGEventType values that don't exist in the Swift `CGEventType` enum but do
/// arrive at an event tap. These are the trackpad gesture events.
enum RawEventType {
    static let rotate: UInt32 = 18
    static let beginGesture: UInt32 = 19
    static let endGesture: UInt32 = 20
    static let gesture: UInt32 = 29
    static let magnify: UInt32 = 30
    static let swipe: UInt32 = 31
    static let smartMagnify: UInt32 = 32
    static let pressure: UInt32 = 34
    static let directTouch: UInt32 = 37

    static let all: [UInt32] = [rotate, beginGesture, endGesture, gesture,
                                magnify, swipe, smartMagnify, pressure, directTouch]

    static func name(_ t: UInt32) -> String {
        switch t {
        case 1: return "leftMouseDown";   case 2: return "leftMouseUp"
        case 3: return "rightMouseDown";  case 4: return "rightMouseUp"
        case 5: return "mouseMoved";      case 6: return "leftMouseDragged"
        case 7: return "rightMouseDragged"
        case 10: return "keyDown";        case 11: return "keyUp"
        case 12: return "flagsChanged";   case 22: return "scrollWheel"
        case 25: return "otherMouseDown"; case 26: return "otherMouseUp"
        case 27: return "otherMouseDragged"
        case rotate: return "rotate";     case beginGesture: return "beginGesture"
        case endGesture: return "endGesture"; case gesture: return "gesture"
        case magnify: return "magnify";   case swipe: return "swipe"
        case smartMagnify: return "smartMagnify"; case pressure: return "pressure"
        case directTouch: return "directTouch"
        default: return "type\(t)"
        }
    }
}

/// A session-wide CGEventTap that stays alive for the life of the app. It feeds every
/// event to `handler`; returning `false` swallows the event (used for the hotkeys).
final class InputTap {
    /// Return true to let the event through, false to swallow it.
    var handler: ((UInt32, CGEvent) -> Bool)?

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var thread: Thread?
    private var runLoop: CFRunLoop?

    private static let mask: CGEventMask = {
        var m: CGEventMask = 0
        let standard: [CGEventType] = [
            .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
            .mouseMoved, .leftMouseDragged, .rightMouseDragged,
            .keyDown, .keyUp, .flagsChanged, .scrollWheel,
            .otherMouseDown, .otherMouseUp, .otherMouseDragged,
        ]
        for t in standard { m |= (1 << CGEventMask(t.rawValue)) }
        for t in RawEventType.all { m |= (1 << CGEventMask(t)) }
        return m
    }()

    var isRunning: Bool { tap != nil }

    /// Starts the tap on its own thread + run loop so a busy main thread can never
    /// stall event delivery (which macOS punishes by disabling the tap).
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: InputTap.mask,
            callback: { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<InputTap>.fromOpaque(refcon).takeUnretainedValue()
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
        t.name = "MacTask.InputTap"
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

    private func dispatch(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // The system disables a tap that is too slow or when the user changes input
        // settings. Re-arm it instead of silently dying.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        let keep = handler?(type.rawValue, event) ?? true
        return keep ? Unmanaged.passUnretained(event) : nil
    }
}
