import Cocoa
import CoreGraphics
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let tap = InputTap()
    private let recorder = Recorder()
    private let player = Player()

    private var macro = Macro()
    private var macroURL: URL?
    private var uiTimer: Timer?
    private var recordStart = Date()

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()
        loadSettings()
        if let m = try? Macro.read(from: Paths.lastMacro) { macro = m }

        recorder.onProgress = { [weak self] _, _ in self?.scheduleBadgeRefresh() }
        player.onFinished = { [weak self] in self?.refreshUI() }
        player.onProgress = { [weak self] _, _, _ in self?.scheduleBadgeRefresh() }

        tap.handler = { [weak self] type, event in
            self?.handle(type: type, event: event) ?? true
        }

        if requestAccessibility() { startTap() } else { pollForAccessibility() }

        uiTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.refreshUI()
        }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        player.stop()
        if recorder.isRecording { macro = recorder.finish(name: macro.name) }
        try? macro.write(to: Paths.lastMacro)
        saveSettings()
        tap.stop()
    }

    // MARK: - Permissions

    @discardableResult
    private func requestAccessibility() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// The user grants Accessibility in System Settings while we're already running,
    /// so wait for it rather than requiring a relaunch.
    private func pollForAccessibility() {
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if AXIsProcessTrusted() {
                timer.invalidate()
                self.startTap()
                self.refreshUI()
            }
        }
    }

    private func startTap() {
        if !tap.start() {
            NSLog("MacTask: could not create event tap")
        }
    }

    // MARK: - Event routing

    /// Runs on the tap thread. Returns false to swallow the event.
    private func handle(type: UInt32, event: CGEvent) -> Bool {
        if type == 10 { // keyDown
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            let isSynthetic = event.getIntegerValueField(.eventSourceUserData) == kMacTaskMagic
            // Mask down to the real modifier bits: F-keys also set `fn` and numericPad,
            // which would otherwise never match a bare-F9 hotkey.
            let mods = event.flags.rawValue & 0x1F0000
            let hyper: UInt64 = CGEventFlags.maskControl.rawValue
                             | CGEventFlags.maskAlternate.rawValue
                             | CGEventFlags.maskCommand.rawValue
            let isHyper = (mods & hyper) == hyper && (mods & CGEventFlags.maskShift.rawValue) == 0
            let bare = mods == 0

            if !isSynthetic {
                if (isHyper && code == 15) || (bare && code == 101) {        // ⌃⌥⌘R or F9
                    DispatchQueue.main.async { self.toggleRecord(nil) }
                    return false
                }
                if (isHyper && code == 35) || (bare && code == 109) {        // ⌃⌥⌘P or F10
                    DispatchQueue.main.async { self.togglePlay(nil) }
                    return false
                }
                // Esc aborts a runaway playback, but in the background the user is busy
                // elsewhere and their Esc is meant for that.
                if code == 53 && player.isPlaying && !player.isPlayingInBackground {
                    DispatchQueue.main.async { self.player.stop() }
                    return false
                }
            }
        }
        recorder.capture(type: type, event: event)
        return true
    }

    // MARK: - Actions

    @objc func toggleRecord(_ sender: Any?) {
        guard ensureTapRunning() else { return }
        if recorder.isRecording {
            macro = recorder.finish(name: macro.name == "Untitled" ? defaultName() : macro.name)
            macroURL = nil
            try? macro.write(to: Paths.lastMacro)
        } else {
            player.stop()
            player.clearIssues()
            recordStart = Date()
            recorder.start()
        }
        refreshUI()
    }

    @objc func togglePlay(_ sender: Any?) {
        guard ensureTapRunning() else { return }
        if player.isPlaying {
            player.stop()
        } else {
            if recorder.isRecording { macro = recorder.finish(name: defaultName()) }
            guard !macro.isEmpty else { NSSound.beep(); return }
            if player.inBackground && !macro.canPlayInBackground {
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "This recording can't play in the background"
                alert.informativeText = "It doesn't include which apps and windows it was made in. Record it again, or turn off Play in Background."
                alert.runModal()
                return
            }
            player.play(macro)
        }
        refreshUI()
    }

    private func ensureTapRunning() -> Bool {
        if tap.isRunning { return true }
        if AXIsProcessTrusted() { startTap(); return tap.isRunning }
        requestAccessibility()
        openAccessibilitySettings(nil)
        return false
    }

    @objc func openAccessibilitySettings(_ sender: Any?) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc func clearMacro(_ sender: Any?) {
        player.stop()
        recorder.cancel()
        player.clearIssues()
        macro = Macro()
        macroURL = nil
        try? macro.write(to: Paths.lastMacro)
        refreshUI()
    }

    @objc func saveMacro(_ sender: Any?) {
        guard !macro.isEmpty else { NSSound.beep(); return }
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = macro.name + ".mactask"
        panel.allowedContentTypes = [UTType(filenameExtension: "mactask") ?? .json]
        panel.directoryURL = Paths.supportDir
        if panel.runModal() == .OK, let url = panel.url {
            macro.name = url.deletingPathExtension().lastPathComponent
            try? macro.write(to: url)
            macroURL = url
            refreshUI()
        }
    }

    @objc func openMacro(_ sender: Any?) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mactask") ?? .json, .json]
        panel.directoryURL = Paths.supportDir
        if panel.runModal() == .OK, let url = panel.url, let m = try? Macro.read(from: url) {
            macro = m
            macroURL = url
            try? macro.write(to: Paths.lastMacro)
            refreshUI()
        }
    }

    @objc func setRepeats(_ sender: NSMenuItem) {
        player.repeats = sender.tag
        saveSettings()
    }

    @objc func setSpeed(_ sender: NSMenuItem) {
        player.speed = Double(sender.tag) / 100.0
        saveSettings()
    }

    @objc func toggleMouseMoves(_ sender: NSMenuItem) {
        recorder.captureMouseMoves.toggle()
        saveSettings()
    }

    @objc func toggleRestoreCursor(_ sender: NSMenuItem) {
        player.restoreCursorWhenDone.toggle()
        saveSettings()
    }

    @objc func toggleBackground(_ sender: NSMenuItem) {
        player.inBackground.toggle()
        saveSettings()
    }

    @objc func quit(_ sender: Any?) { NSApp.terminate(nil) }

    // MARK: - Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private var badgeRefreshPending = false
    private func scheduleBadgeRefresh() {
        guard !badgeRefreshPending else { return }
        badgeRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            self?.badgeRefreshPending = false
            self?.refreshUI()
        }
    }

    private func refreshUI() {
        guard let button = statusItem.button else { return }
        let symbol: String
        var tint: NSColor? = nil
        var title = ""

        if recorder.isRecording {
            symbol = "record.circle.fill"
            tint = .systemRed
            let secs = Int(Date().timeIntervalSince(recordStart))
            title = String(format: " %d:%02d · %d", secs / 60, secs % 60, recorder.count)
        } else if player.isPlaying {
            symbol = "play.circle.fill"
            tint = .systemGreen
            title = macro.isEmpty ? "" : " ▶"
        } else if !tap.isRunning {
            symbol = "exclamationmark.triangle"
            tint = .systemOrange
        } else {
            symbol = macro.isEmpty ? "record.circle"
                : player.issues.isEmpty ? "play.circle" : "exclamationmark.circle"
        }

        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "MacTask")
        button.image?.isTemplate = (tint == nil)
        button.contentTintColor = tint
        button.title = title
        button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
    }

    // MARK: - Menu

    func menuWillOpen(_ menu: NSMenu) { recorder.ownMenu(open: true) }
    func menuDidClose(_ menu: NSMenu) { recorder.ownMenu(open: false) }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !tap.isRunning {
            let warn = NSMenuItem(title: "Accessibility permission needed", action: nil, keyEquivalent: "")
            warn.isEnabled = false
            menu.addItem(warn)
            menu.addItem(withTitle: "Open Privacy & Security…",
                         action: #selector(openAccessibilitySettings(_:)), keyEquivalent: "")
                .target = self
            menu.addItem(.separator())
        }

        let status: String
        if recorder.isRecording {
            status = "Recording… \(recorder.count) events"
        } else if player.isPlaying {
            status = "Playing…"
        } else if macro.isEmpty {
            status = "No recording"
        } else {
            status = String(format: "%@ · %.1fs · %d events", macro.name, macro.duration, macro.events.count)
        }
        let head = NSMenuItem(title: status, action: nil, keyEquivalent: "")
        head.isEnabled = false
        menu.addItem(head)
        if !macro.isEmpty && !recorder.isRecording {
            let detail = NSMenuItem(title: "   " + macro.summary, action: nil, keyEquivalent: "")
            detail.isEnabled = false
            menu.addItem(detail)
        }
        menu.addItem(.separator())

        add(menu, recorder.isRecording ? "Stop Recording" : "Record",
            #selector(toggleRecord(_:)), key: "r", mods: [.control, .option, .command])
        add(menu, player.isPlaying ? "Stop Playback" : "Play",
            #selector(togglePlay(_:)), key: "p", mods: [.control, .option, .command])
            .isEnabled = !macro.isEmpty || player.isPlaying || recorder.isRecording

        let bg = add(menu, "Play in Background", #selector(toggleBackground(_:)), key: "")
        bg.state = player.inBackground ? .on : .off
        bg.toolTip = "Plays into the apps you recorded in, so you can keep working in another window."

        if !player.isPlaying && !player.issues.isEmpty {
            let n = player.issues.values.reduce(0, +)
            let item = NSMenuItem(title: "\(n) step\(n == 1 ? "" : "s") couldn't be done", action: nil, keyEquivalent: "")
            let sub = NSMenu()
            for (issue, count) in player.issues.sorted(by: { $0.key < $1.key }) {
                sub.addItem(withTitle: count > 1 ? "\(issue) (\(count)×)" : issue, action: nil, keyEquivalent: "")
            }
            item.submenu = sub
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // Repeat
        let repeatItem = NSMenuItem(title: "Repeat", action: nil, keyEquivalent: "")
        let repeatMenu = NSMenu()
        for (label, n) in [("Once", 1), ("2×", 2), ("5×", 5), ("10×", 10), ("100×", 100), ("Until stopped", 0)] {
            let it = NSMenuItem(title: label, action: #selector(setRepeats(_:)), keyEquivalent: "")
            it.target = self; it.tag = n
            it.state = (player.repeats == n) ? .on : .off
            repeatMenu.addItem(it)
        }
        repeatItem.submenu = repeatMenu
        menu.addItem(repeatItem)

        // Speed
        let speedItem = NSMenuItem(title: "Speed", action: nil, keyEquivalent: "")
        let speedMenu = NSMenu()
        for (label, pct) in [("0.25×", 25), ("0.5×", 50), ("Normal", 100), ("2×", 200), ("4×", 400), ("8×", 800)] {
            let it = NSMenuItem(title: label, action: #selector(setSpeed(_:)), keyEquivalent: "")
            it.target = self; it.tag = pct
            it.state = (Int((player.speed * 100).rounded()) == pct) ? .on : .off
            speedMenu.addItem(it)
        }
        speedItem.submenu = speedMenu
        menu.addItem(speedItem)

        // Capture options
        let optItem = NSMenuItem(title: "Capture", action: nil, keyEquivalent: "")
        let optMenu = NSMenu()
        let mm = NSMenuItem(title: "Mouse & trackpad movement", action: #selector(toggleMouseMoves(_:)), keyEquivalent: "")
        mm.target = self; mm.state = recorder.captureMouseMoves ? .on : .off
        optMenu.addItem(mm)
        for (label, on) in [("Keyboard & modifiers", true), ("Clicks & drags", true),
                            ("Scrolling", true), ("Pinch, rotate & swipe gestures", true)] {
            let it = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            it.state = on ? .on : .off
            it.isEnabled = false
            optMenu.addItem(it)
        }
        optMenu.addItem(.separator())
        let rc = NSMenuItem(title: "Restore cursor after playback", action: #selector(toggleRestoreCursor(_:)), keyEquivalent: "")
        rc.target = self; rc.state = player.restoreCursorWhenDone ? .on : .off
        optMenu.addItem(rc)
        optItem.submenu = optMenu
        menu.addItem(optItem)

        menu.addItem(.separator())
        add(menu, "Open Macro…", #selector(openMacro(_:)), key: "o", mods: [.command])
        add(menu, "Save Macro…", #selector(saveMacro(_:)), key: "s", mods: [.command])
            .isEnabled = !macro.isEmpty
        add(menu, "Clear Recording", #selector(clearMacro(_:)), key: "")
            .isEnabled = !macro.isEmpty

        menu.addItem(.separator())
        let hint = NSMenuItem(title: player.inBackground ? "⌃⌥⌘P stops playback" : "Esc stops playback", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        add(menu, "Quit MacTask", #selector(quit(_:)), key: "q", mods: [.command])
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector,
                     key: String, mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = self
        menu.addItem(item)
        return item
    }

    // MARK: - Settings

    private func defaultName() -> String {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH-mm-ss"
        return "Recording \(f.string(from: Date()))"
    }

    private func saveSettings() {
        let d = UserDefaults.standard
        d.set(player.repeats, forKey: "repeats")
        d.set(player.speed, forKey: "speed")
        d.set(player.inBackground, forKey: "playInBackground")
        d.set(recorder.captureMouseMoves, forKey: "captureMouseMoves")
        d.set(player.restoreCursorWhenDone, forKey: "restoreCursor")
    }

    private func loadSettings() {
        let d = UserDefaults.standard
        d.register(defaults: ["repeats": 1, "speed": 1.0,
                              "captureMouseMoves": true, "restoreCursor": true])
        player.repeats = d.integer(forKey: "repeats")
        player.speed = d.double(forKey: "speed")
        player.inBackground = d.bool(forKey: "playInBackground")
        recorder.captureMouseMoves = d.bool(forKey: "captureMouseMoves")
        player.restoreCursorWhenDone = d.bool(forKey: "restoreCursor")
    }
}
