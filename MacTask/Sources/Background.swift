import Cocoa
import ApplicationServices

/// What a recorded event was aimed at. Positions are relative to the window, so
/// background playback still works if the window has moved since.
struct EventTarget: Codable {
    var bundleID: String
    var appName: String
    var windowTitle: String? = nil
    /// Offset from the window's top-left corner, and the window's size at the time.
    var offset: CGPoint? = nil
    var windowSize: CGSize? = nil
    /// The control that was clicked.
    var role: String? = nil
    var label: String? = nil
    var identifier: String? = nil
    /// Titles from the menu bar down, e.g. ["File", "Save"]. Empty for a menu that
    /// isn't in the menu bar (context menus and pop-ups).
    var menuPath: [String]? = nil
}

// MARK: - Accessibility helpers

enum AX {
    static func setTimeout(_ seconds: Float) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), seconds)
    }

    static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func string(_ e: AXUIElement, _ name: String) -> String? {
        guard let s = value(e, name) as? String, !s.isEmpty else { return nil }
        return s
    }

    static func element(_ e: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = value(e, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func children(_ e: AXUIElement) -> [AXUIElement] {
        value(e, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    static func role(_ e: AXUIElement) -> String? { string(e, kAXRoleAttribute) }
    static func label(_ e: AXUIElement) -> String? {
        string(e, kAXTitleAttribute) ?? string(e, kAXDescriptionAttribute)
    }

    static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = value(e, kAXPositionAttribute), CFGetTypeID(p) == AXValueGetTypeID(),
              let s = value(e, kAXSizeAttribute), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &origin)
        AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    static func hit(_ root: AXUIElement, _ p: CGPoint) -> AXUIElement? {
        var e: AXUIElement?
        return AXUIElementCopyElementAtPosition(root, Float(p.x), Float(p.y), &e) == .success ? e : nil
    }

    static func pid(_ e: AXUIElement) -> pid_t? {
        var p: pid_t = 0
        return AXUIElementGetPid(e, &p) == .success ? p : nil
    }

    static func canPress(_ e: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(e, &names) == .success else { return false }
        return (names as? [String])?.contains(kAXPressAction) ?? false
    }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    static let popUpRoles: Set<String> = ["AXPopUpButton", "AXMenuButton"]
    private static let containerRoles: Set<String> = ["AXWindow", "AXSheet", "AXWebArea", "AXScrollArea", "AXApplication"]

    /// A click often lands on the text or icon inside a button, so climb to the
    /// control itself. Returns the original element if nothing above it is a control.
    static func control(at e: AXUIElement) -> AXUIElement {
        var cur = e
        for _ in 0..<5 {
            let r = role(cur) ?? ""
            if containerRoles.contains(r) { break }
            if textRoles.contains(r) || popUpRoles.contains(r) || canPress(cur) { return cur }
            guard let up = element(cur, kAXParentAttribute) else { break }
            cur = up
        }
        return e
    }
}

// MARK: - Recording side

enum TargetResolver {
    static func app(pid: pid_t) -> EventTarget? {
        guard let app = NSRunningApplication(processIdentifier: pid),
              let id = app.bundleIdentifier ?? app.executableURL?.path else { return nil }
        return EventTarget(bundleID: id, appName: app.localizedName ?? id)
    }

    static func focusedApp() -> EventTarget? {
        let sys = AXUIElementCreateSystemWide()
        let pid = AX.element(sys, kAXFocusedApplicationAttribute).flatMap(AX.pid)
            ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        return pid.flatMap(app(pid:))
    }

    static func at(_ point: CGPoint) -> EventTarget? {
        guard let hit = AX.hit(AXUIElementCreateSystemWide(), point),
              let pid = AX.pid(hit), var t = app(pid: pid) else { return nil }
        // Asking our own UI about itself from another thread can deadlock.
        if pid == getpid() { return t }

        let control = AX.control(at: hit)
        t.role = AX.role(control)
        t.label = AX.label(control)
        t.identifier = AX.string(control, kAXIdentifierAttribute)

        if let r = AX.role(hit), r.hasPrefix("AXMenu"), r != "AXMenuButton" {
            t.role = r
            t.menuPath = menuPath(of: hit)
            return t
        }
        let window = AX.role(hit) == "AXWindow" ? hit : AX.element(hit, kAXWindowAttribute)
        if let window, let f = AX.frame(window) {
            t.windowTitle = AX.string(window, kAXTitleAttribute)
            t.offset = CGPoint(x: point.x - f.minX, y: point.y - f.minY)
            t.windowSize = f.size
        }
        return t
    }

    private static func menuPath(of item: AXUIElement) -> [String] {
        var path: [String] = []
        var cur: AXUIElement? = item
        while let e = cur, let r = AX.role(e) {
            if r == "AXMenuBar" { return path }
            if r == "AXMenuItem" || r == "AXMenuBarItem" {
                guard let title = AX.string(e, kAXTitleAttribute) else { return [] }
                path.insert(title, at: 0)
            } else if r != "AXMenu" { return [] }
            cur = AX.element(e, kAXParentAttribute)
        }
        return []
    }
}

// MARK: - Playback side

/// Replays events straight into the apps they were recorded in. The real cursor and
/// the focused window are left alone. Use from a single thread.
final class BackgroundSession {
    /// Steps that could not be performed, with how often each happened.
    private(set) var issues: [String: Int] = [:]

    private static let systemUI: Set<String> = [
        "com.apple.dock", "com.apple.Spotlight", "com.apple.controlcenter",
        "com.apple.notificationcenterui", "com.apple.systemuiserver", "com.apple.WindowManager",
    ]

    private enum MouseAction {
        case press(AXUIElement, String)                          // on release
        case raw(pid_t, CGWindowID, CGPoint)                     // window's top-left
        case menuBar(EventTarget)                                // press-drag-release in a menu
    }
    private var mouse: MouseAction?
    private var lastMouseEvent: CGEvent?
    private var heldKeys: [Int64: pid_t] = [:]
    private var flagsPid: pid_t?
    private var scroll: (pid: pid_t, window: CGWindowID, origin: CGPoint)?

    init() { AX.setTimeout(1.0) }

    func perform(_ e: RecordedEvent) {
        guard let ev = e.cgEvent else { return }
        ev.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
        switch e.type {
        case 10, 11, 12: key(e, ev)
        case 1, 3, 25: mouseDown(e, ev)
        case 2, 4, 26: mouseUp(e, ev)
        case 6, 7, 27:
            if case let .raw(pid, window, origin)? = mouse {
                post(ev, pid: pid, window: window, origin: origin)
                lastMouseEvent = ev
            }
        case 22: scrollWheel(e, ev)
        case RawEventType.gesture:
            // Every touch sends generic gesture events; only these subtypes do something
            // that scrolling and clicking don't already cover: rotate, pinch, swipe, smart zoom.
            if let f = CGEventField(rawValue: 110), [5, 8, 16, 22].contains(ev.getIntegerValueField(f)) {
                note("Trackpad gestures need normal playback")
            }
        case RawEventType.rotate, RawEventType.magnify, RawEventType.swipe, RawEventType.smartMagnify:
            note("Trackpad gestures need normal playback")
        default: break   // plain cursor movement has no background equivalent
        }
    }

    /// Lets go of anything still held, e.g. when playback is stopped midway.
    func finish() {
        for (code, pid) in heldKeys {
            guard let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: false) else { continue }
            up.flags = []
            up.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
            up.postToPid(pid)
        }
        heldKeys = [:]
        if let pid = flagsPid, let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
            e.type = .flagsChanged
            e.flags = []
            e.setIntegerValueField(.eventSourceUserData, value: kMacTaskMagic)
            e.postToPid(pid)
        }
        flagsPid = nil
        if case let .raw(pid, window, origin)? = mouse, let last = lastMouseEvent {
            switch last.type {
            case .leftMouseDown, .leftMouseDragged: last.type = .leftMouseUp
            case .rightMouseDown, .rightMouseDragged: last.type = .rightMouseUp
            default: last.type = .otherMouseUp
            }
            shift = .zero   // its location is already the current one
            post(last, pid: pid, window: window, origin: origin)
        }
        mouse = nil
        scroll = nil
    }

    private func note(_ issue: String) { issues[issue, default: 0] += 1 }

    // MARK: Keyboard

    private func key(_ e: RecordedEvent, _ ev: CGEvent) {
        let code = ev.getIntegerValueField(.keyboardEventKeycode)
        if e.type == 11 {
            if let pid = heldKeys.removeValue(forKey: code) { ev.postToPid(pid) }
            return
        }
        guard let t = e.target else {
            if e.type == 10 { note("Couldn't tell which app a key press was for") }
            return
        }
        if e.type == 12 {
            // Modifiers alone aren't worth reporting; the key they go with will be.
            guard !Self.systemUI.contains(t.bundleID), let pid = running(t)?.processIdentifier else { return }
            ev.postToPid(pid)
            flagsPid = ev.flags.rawValue & 0x1F0000 == 0 ? nil : pid
            return
        }
        // ⌘Tab only switches apps, which background playback doesn't need.
        if code == 48 && ev.flags.contains(.maskCommand) { return }
        guard let pid = reachable(t) else { return }
        ev.postToPid(pid)
        heldKeys[code] = pid
    }

    // MARK: Mouse

    private func mouseDown(_ e: RecordedEvent, _ ev: CGEvent) {
        mouse = nil
        guard let t = e.target else { note("Couldn't tell what a click was on"); return }
        if let path = t.menuPath {
            if path.isEmpty { note("Context and pop-up menus need normal playback"); return }
            if path.count == 1 { mouse = .menuBar(t); return }   // opening the menu itself
            pressMenu(path, t)
            return
        }
        guard let pid = reachable(t) else { return }
        if e.type == 3 || (e.type == 1 && ev.flags.contains(.maskControl)) {
            // It would open a menu on top of whatever the user is doing.
            note("Context and pop-up menus need normal playback")
            return
        }
        if let r = t.role, AX.popUpRoles.contains(r) {
            note("Context and pop-up menus need normal playback")
            return
        }
        guard let offset = t.offset, let window = window(for: t, pid: pid), let frame = AX.frame(window) else { return }
        let point = CGPoint(x: frame.minX + offset.x, y: frame.minY + offset.y)
        let modified = !ev.flags.intersection([.maskCommand, .maskShift, .maskAlternate]).isEmpty

        let control = find(t, at: point, in: window, pid: pid)
        if let control, e.type == 1, !modified, !AX.textRoles.contains(t.role ?? ""), AX.canPress(control) {
            mouse = .press(control, t.appName)
            return
        }
        // Without the control, clicking blind is only sensible if the layout is unchanged.
        if control == nil && t.role != nil && !sameSize(frame.size, t.windowSize) {
            note("Couldn't find “\(t.label ?? "a control")” in \(t.appName)")
            return
        }
        if let control, AX.textRoles.contains(t.role ?? "") {
            AXUIElementSetAttributeValue(control, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
        // A sheet is its own window as far as event delivery is concerned.
        let top = control.flatMap { AX.element($0, kAXTopLevelUIElementAttribute) } ?? window
        guard let topFrame = AX.frame(top), let id = windowID(top, pid: pid, frame: topFrame) else {
            note("Couldn't click in \(t.appName)")
            return
        }
        // Keep the click on the control if it has moved within the window.
        var target = point
        if let control, let f = AX.frame(control), !f.contains(point) { target = CGPoint(x: f.midX, y: f.midY) }
        let recorded = ev.location
        let origin = CGPoint(x: topFrame.minX, y: topFrame.minY)
        shift = CGPoint(x: target.x - recorded.x, y: target.y - recorded.y)
        mouse = .raw(pid, id, origin)
        post(ev, pid: pid, window: id, origin: origin)
        lastMouseEvent = ev
    }

    private func mouseUp(_ e: RecordedEvent, _ ev: CGEvent) {
        defer { mouse = nil }
        switch mouse {
        case .press(let control, let app)?:
            let err = AXUIElementPerformAction(control, kAXPressAction as CFString)
            // cannotComplete means the app is still busy with the press, e.g. showing a dialog.
            if err != .success && err != .cannotComplete { note("A button in \(app) didn't respond") }
        case .raw(let pid, let window, let origin)?:
            post(ev, pid: pid, window: window, origin: origin)
        case .menuBar?:
            if let t = e.target, let path = t.menuPath, path.count > 1 { pressMenu(path, t) }
        case nil: break
        }
    }

    private func scrollWheel(_ e: RecordedEvent, _ ev: CGEvent) {
        if let t = e.target {   // first event of a new scroll
            scroll = nil
            guard let pid = reachable(t), let offset = t.offset, let w = window(for: t, pid: pid),
                  let f = AX.frame(w), let id = windowID(w, pid: pid, frame: f) else { return }
            let recorded = ev.location
            shift = CGPoint(x: f.minX + offset.x - recorded.x, y: f.minY + offset.y - recorded.y)
            scroll = (pid, id, f.origin)
        }
        if let s = scroll { post(ev, pid: s.pid, window: s.window, origin: s.origin) }
    }

    /// Recorded screen position → where that spot is now.
    private var shift = CGPoint.zero

    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    /// Private, but without it a background click arrives with no position in the window.
    private static let setWindowLocation: SetWindowLocation? = symbol("CGEventSetWindowLocation")

    private func post(_ ev: CGEvent, pid: pid_t, window: CGWindowID, origin: CGPoint) {
        guard let setLocation = Self.setWindowLocation else {
            note("This version of macOS doesn't allow background clicks and scrolling")
            return
        }
        let p = CGPoint(x: ev.location.x + shift.x, y: ev.location.y + shift.y)
        ev.location = p
        // 51 is the event's window number; the public pair covers hit-testing.
        for raw in [51, 91, 92] as [UInt32] {
            if let f = CGEventField(rawValue: raw) { ev.setIntegerValueField(f, value: Int64(window)) }
        }
        setLocation(ev, CGPoint(x: p.x - origin.x, y: p.y - origin.y))
        ev.postToPid(pid)
    }

    // MARK: Finding things

    private func running(_ t: EventTarget) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: t.bundleID).first
            ?? NSWorkspace.shared.runningApplications.first { $0.executableURL?.path == t.bundleID }
    }

    private func reachable(_ t: EventTarget) -> pid_t? {
        // Clicks on MacTask's own menu, e.g. to stop the recording.
        if t.bundleID == Bundle.main.bundleIdentifier { return nil }
        if Self.systemUI.contains(t.bundleID) {
            note("The Dock, Spotlight and menu bar icons need normal playback")
            return nil
        }
        guard let app = running(t) else { note("\(t.appName) isn't open"); return nil }
        return app.processIdentifier
    }

    private func window(for t: EventTarget, pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        // The list leaves out windows on other desktops, including while the user is in a
        // full-screen app, but the main window can still be reached directly.
        let listed = AX.value(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let direct = [kAXMainWindowAttribute, kAXFocusedWindowAttribute].compactMap { AX.element(app, $0) }
        let open = (listed + direct)
            .filter { AX.value($0, kAXMinimizedAttribute) as? Bool != true }
        if let title = t.windowTitle, let w = open.first(where: { AX.string($0, kAXTitleAttribute) == title }) { return w }
        // Titles change with the document or tab, so fall back to the app's main window.
        if let w = open.first(where: { AX.value($0, kAXMainAttribute) as? Bool == true }) ?? open.first { return w }
        note("\(t.appName) has no open window on this desktop")
        return nil
    }

    /// The recorded control: at its old spot if it's still there, otherwise anywhere in
    /// the window with the same name.
    private func find(_ t: EventTarget, at point: CGPoint, in window: AXUIElement, pid: pid_t) -> AXUIElement? {
        guard let role = t.role else { return nil }
        if role == "AXWindow" { return window }   // empty space; titles change, so don't match on them
        func matches(_ e: AXUIElement) -> Bool {
            guard AX.role(e) == role else { return false }
            if t.label == nil && t.identifier == nil { return true }
            if let l = t.label { return AX.label(e) == l }
            return AX.string(e, kAXIdentifierAttribute) == t.identifier
        }
        var here = AX.hit(AXUIElementCreateApplication(pid), point).map(AX.control(at:))
        // Another window of the same app may be covering this one.
        if let h = here, let w = AX.element(h, kAXWindowAttribute), !CFEqual(w, window) { here = nil }
        if let h = here, matches(h) { return h }

        if t.label != nil || t.identifier != nil {
            let deadline = Date().addingTimeInterval(1)
            var queue = [window], i = 0
            while i < queue.count, i < 4000, Date() < deadline {
                let e = queue[i]; i += 1
                if matches(e) { return e }
                queue.append(contentsOf: AX.children(e))
            }
        }
        // Same kind of control in the same place under a new name, e.g. Play → Pause.
        if let h = here, AX.role(h) == role, sameSize(AX.frame(window)?.size, t.windowSize) { return h }
        return nil
    }

    private func sameSize(_ a: CGSize?, _ b: CGSize?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    private func pressMenu(_ path: [String], _ t: EventTarget) {
        guard let pid = reachable(t) else { return }
        guard var cur = AX.element(AXUIElementCreateApplication(pid), kAXMenuBarAttribute) else {
            note("Couldn't reach \(t.appName)'s menus"); return
        }
        for title in path {
            // Items sit inside an AXMenu wrapper below the first level.
            let items = AX.children(cur).flatMap { AX.role($0) == "AXMenu" ? AX.children($0) : [$0] }
            guard let next = items.first(where: { AX.string($0, kAXTitleAttribute) == title }) else {
                note("Couldn't find the menu item “\(path.joined(separator: " › "))” in \(t.appName)")
                return
            }
            cur = next
        }
        if !AX.children(cur).isEmpty { return }   // only opened a submenu
        let err = AXUIElementPerformAction(cur, kAXPressAction as CFString)
        if err != .success && err != .cannotComplete {
            note("The menu item “\(path.joined(separator: " › "))” in \(t.appName) didn't respond")
        }
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    private static let getWindow: GetWindow? = symbol("_AXUIElementGetWindow")

    private func windowID(_ w: AXUIElement, pid: pid_t, frame: CGRect) -> CGWindowID? {
        var id: CGWindowID = 0
        if let get = Self.getWindow, get(w, &id) == .success, id != 0 { return id }
        let list = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list where info[kCGWindowOwnerPID as String] as? pid_t == pid {
            guard let b = info[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r == frame else { continue }
            return info[kCGWindowNumber as String] as? CGWindowID
        }
        return nil
    }

    private static func symbol<T>(_ name: String) -> T? {
        guard let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }
}
