import Cocoa

enum TimeMode: String, CaseIterable {
    case clock = "Follow the Clock", dawn = "Always Dawn", day = "Always Day",
         dusk = "Always Dusk", night = "Always Night", timelapse = "Time-lapse (1 h every 8 s)"

    var fixedHour: Double? {
        switch self {
        case .dawn: return 6.7
        case .day: return 12.5
        case .dusk: return 19.2
        case .night: return 23.0
        default: return nil
        }
    }
}

/// A borderless window that sits at desktop level on one screen: above the
/// desktop picture, below desktop icons and every app.
final class WallpaperWindow: NSWindow {
    let view: SkylineView

    init(screen: NSScreen, seed: UInt64) {
        view = SkylineView(frame: NSRect(origin: .zero, size: screen.frame.size), seed: seed)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = true
        hasShadow = false
        backgroundColor = .black
        isReleasedWhenClosed = false
        contentView = view
    }
}

/// Weather menu choice: the real weather, or a pinned one (handy for a look at each).
enum WeatherMode: String, CaseIterable {
    case live = "Live Weather", clear = "Clear", cloudy = "Cloudy", fog = "Fog", rain = "Rain", snow = "Snow", storm = "Storm"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var windows: [WallpaperWindow] = []
    private var paused = false        // by the user
    private var asleep = false        // screens off or locked
    private let vitals = Vitals()
    private let weather = WeatherService()
    private var vitalsTimer: Timer?
    private let smogItem = NSMenuItem(), busyItem = NSMenuItem(), weatherItem = NSMenuItem()
    private let timelapseStart = (CACurrentMediaTime(), Double(Calendar.current.component(.hour, from: Date())))

    private let defaults = UserDefaults.standard
    private var mode: TimeMode {
        get { TimeMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .clock }
        set { defaults.set(newValue.rawValue, forKey: "mode") }
    }
    private var weatherMode: WeatherMode {
        get { WeatherMode(rawValue: defaults.string(forKey: "weather") ?? "") ?? .live }
        set { defaults.set(newValue.rawValue, forKey: "weather") }
    }
    /// Smog from memory and activity from CPU; on unless switched off in the menu.
    private var reacts: Bool {
        get { defaults.object(forKey: "reacts") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "reacts") }
    }
    private var seed: UInt64 {
        get { UInt64(defaults.integer(forKey: "seed") == 0 ? 95 : defaults.integer(forKey: "seed")) }
        set { defaults.set(Int(truncatingIfNeeded: newValue & 0x7FFF_FFFF), forKey: "seed") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "building.2.crop.circle", accessibilityDescription: "Skyline")
        statusItem.button?.image?.isTemplate = true
        rebuildMenu()
        rebuildWindows()

        weather.onChange = { [weak self] in self?.pushMood() }
        weather.start()
        vitals.sample()
        vitalsTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.vitals.sample()
            self?.pushMood()
        }
        vitalsTimer?.tolerance = 1

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(sleep), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        ws.addObserver(self, selector: #selector(wake), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        let dn = DistributedNotificationCenter.default()
        dn.addObserver(self, selector: #selector(sleep), name: .init("com.apple.screenIsLocked"), object: nil)
        dn.addObserver(self, selector: #selector(wake), name: .init("com.apple.screenIsUnlocked"), object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(powerChanged),
                                               name: .NSProcessInfoPowerStateDidChange, object: nil)
        schedule()
    }

    // MARK: Timing

    /// `defaults write com.aarushgupta.skyline fps 30` to trade smoothness for battery.
    private var fps: Int {
        get { defaults.integer(forKey: "fps") == 0 ? 60 : defaults.integer(forKey: "fps") }
        set { defaults.set(newValue, forKey: "fps") }
    }

    /// Each screen's view runs off its own display link (60 fps, 30 in Low Power Mode).
    private func schedule() {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        for w in windows {
            if paused || asleep || !w.occlusionState.contains(.visible) { w.view.stop() }
            else { w.view.start(lowPower: lowPower) }
        }
    }

    private func currentHour() -> Double {
        if mode == .timelapse {
            return (timelapseStart.1 + (CACurrentMediaTime() - timelapseStart.0) / 8).truncatingRemainder(dividingBy: 24)
        }
        if let fixed = mode.fixedHour { return fixed }
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
    }

    /// Hand every screen the mood it should drift toward.
    private func pushMood() {
        var m = Mood()
        if reacts { m.smog = vitals.smog; m.busy = vitals.busy }
        switch weatherMode {
        case .live: m.weather = weather.kind; m.intensity = weather.intensity
        case .clear: m.weather = .clear
        case .cloudy: m.weather = .cloudy; m.intensity = 1
        case .fog: m.weather = .fog; m.intensity = 1
        case .rain: m.weather = .rain; m.intensity = 0.7
        case .snow: m.weather = .snow; m.intensity = 0.7
        case .storm: m.weather = .storm; m.intensity = 1
        }
        windows.forEach { $0.view.scene.moodTarget = m }
    }

    @objc private func sleep() { asleep = true; schedule() }
    @objc private func wake() { asleep = false; schedule() }
    @objc private func powerChanged() { DispatchQueue.main.async { self.schedule() } }
    @objc private func screensChanged() { rebuildWindows() }

    @objc private func occlusionChanged() { schedule() }

    private func rebuildWindows() {
        windows.forEach { $0.view.invalidate(); $0.orderOut(nil) }
        windows = NSScreen.screens.map { WallpaperWindow(screen: $0, seed: seed) }
        for w in windows {
            w.view.hourProvider = { [weak self] in self?.currentHour() ?? 12 }
            w.view.maxFPS = fps
            w.view.scene.setMood(windows.first?.view.scene.moodTarget ?? Mood())
            w.view.step(dt: 0)
            w.orderBack(nil)
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: w)
        }
        schedule()
        pushMood()
    }

    // MARK: Menu

    private func rebuildMenu() {
        let menu = NSMenu()
        menu.delegate = self
        // What the city is reacting to right now (refreshed when the menu opens).
        for i in [smogItem, busyItem, weatherItem] { i.isEnabled = false; menu.addItem(i) }
        refreshStatus()
        let react = item("React to Memory and CPU", #selector(toggleReacts))
        react.state = reacts ? .on : .off
        menu.addItem(react)
        let wx = NSMenuItem(title: "Weather", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for m in WeatherMode.allCases {
            let i = item(m.rawValue, #selector(pickWeather(_:)))
            i.representedObject = m.rawValue
            i.state = m == weatherMode ? .on : .off
            sub.addItem(i)
            if m == .live { sub.addItem(.separator()) }
        }
        wx.submenu = sub
        menu.addItem(wx)
        menu.addItem(.separator())
        menu.addItem(item(paused ? "Resume" : "Pause", #selector(togglePause), "p"))
        menu.addItem(.separator())
        for m in TimeMode.allCases {
            let i = item(m.rawValue, #selector(pickMode(_:)))
            i.representedObject = m.rawValue
            i.state = m == mode ? .on : .off
            menu.addItem(i)
        }
        menu.addItem(.separator())
        menu.addItem(item("New City", #selector(newCity), "n"))
        menu.addItem(item("Save Snapshot to Desktop", #selector(snapshot), "s"))
        menu.addItem(.separator())
        let login = item("Launch at Login", #selector(toggleLogin))
        login.state = LoginItem.isEnabled ? .on : .off
        menu.addItem(login)
        menu.addItem(item("Quit Skyline", #selector(NSApplication.terminate(_:)), "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return i
    }

    func menuWillOpen(_ menu: NSMenu) { refreshStatus() }

    private func refreshStatus() {
        smogItem.title = reacts ? vitals.smogLabel : "Memory: not shown (reacting is off)"
        busyItem.title = reacts ? vitals.busyLabel : "CPU: not shown"
        weatherItem.title = weatherMode == .live ? weather.status : "Weather: pinned to \(weatherMode.rawValue.lowercased())"
    }

    @objc private func toggleReacts() { reacts.toggle(); pushMood(); rebuildMenu() }

    @objc private func pickWeather(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = WeatherMode(rawValue: raw) else { return }
        weatherMode = m
        pushMood()
        rebuildMenu()
    }

    @objc private func togglePause() { paused.toggle(); schedule(); rebuildMenu() }

    @objc private func pickMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let m = TimeMode(rawValue: raw) else { return }
        mode = m
        rebuildMenu()
    }

    @objc private func newCity() {
        seed = UInt64.random(in: 1...0x7FFF_FFFF)
        rebuildWindows()
    }

    @objc private func toggleLogin() {
        try? LoginItem.setEnabled(!LoginItem.isEnabled)
        rebuildMenu()
    }

    /// Writes the current frame of the main screen, at full Retina resolution, to the Desktop.
    @objc private func snapshot() {
        guard let w = windows.first else { return }
        let bs = w.backingScaleFactor
        guard let image = w.view.still(size: CGSize(width: w.frame.width * bs, height: w.frame.height * bs)) else { return }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/Skyline \(stamp).png")
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
    }
}
