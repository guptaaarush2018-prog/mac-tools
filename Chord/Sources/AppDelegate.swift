import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let binder = Binder()
    private var watcher: Watcher?

    // MARK: - Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildStatusItem()

        binder.onChange = { [weak self] in self?.refreshUI() }
        binder.load()

        watcher = Watcher { [weak self] in self?.binder.load() }
        watcher?.start()

        if requestAccessibility() { startTap() } else { pollForAccessibility() }
        refreshUI()
    }

    func applicationWillTerminate(_ notification: Notification) {
        watcher?.stop()
        binder.stop()
    }

    // MARK: - Permissions

    @discardableResult
    private func requestAccessibility() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// The grant happens in System Settings while we are already running, so wait
    /// for it rather than making the user relaunch.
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
        if !binder.start() { NSLog("Chord: could not create event tap") }
    }

    // MARK: - Actions

    @objc func reload(_ sender: Any?) { binder.load() }

    @objc func editConfig(_ sender: Any?) {
        _ = Config.loadOrCreate()          // make sure the file exists to open
        NSWorkspace.shared.open(Paths.file)
    }

    @objc func revealConfig(_ sender: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([Paths.file])
    }

    @objc func openAccessibilitySettings(_ sender: Any?) {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @objc func runBinding(_ sender: NSMenuItem) {
        let bindings = binder.config.bindings
        guard sender.tag >= 0, sender.tag < bindings.count else { return }
        let command = bindings[sender.tag].command
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", command]
        try? task.run()
    }

    @objc func quit(_ sender: Any?) { NSApp.terminate(nil) }

    // MARK: - Status item

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    private func refreshUI() {
        guard let button = statusItem.button else { return }
        let pending = binder.pending
        let problems = !binder.config.problems.isEmpty

        if !binder.isRunning {
            button.image = NSImage(systemSymbolName: "exclamationmark.triangle",
                                   accessibilityDescription: "Chord")
            button.contentTintColor = .systemOrange
            button.title = ""
        } else if !pending.isEmpty {
            // A half-typed chord is invisible otherwise; show what is waiting.
            button.image = nil
            button.contentTintColor = .systemBlue
            button.title = pending.map(\.display).joined(separator: " ") + " …"
        } else {
            button.image = NSImage(systemSymbolName: "command",
                                   accessibilityDescription: "Chord")
            button.contentTintColor = problems ? .systemOrange : nil
            button.title = ""
        }
        button.image?.isTemplate = (button.contentTintColor == nil)
        button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if !binder.isRunning {
            disabled(menu, "Accessibility permission needed")
            add(menu, "Open Privacy & Security…", #selector(openAccessibilitySettings(_:)))
            menu.addItem(.separator())
        }

        let bindings = binder.config.bindings
        disabled(menu, bindings.isEmpty ? "No bindings"
                                        : "\(bindings.count) binding\(bindings.count == 1 ? "" : "s")")
        let width = bindings.map(\.display.count).max() ?? 0
        for (index, binding) in bindings.enumerated() {
            let chord = binding.display.padding(toLength: max(width, 1),
                                                withPad: " ", startingAt: 0)
            let item = add(menu, "\(chord)   \(truncate(binding.command, 46))",
                           #selector(runBinding(_:)))
            item.tag = index
            item.attributedTitle = NSAttributedString(
                string: item.title,
                attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)])
        }

        if !binder.config.problems.isEmpty {
            menu.addItem(.separator())
            disabled(menu, "Problems in chords.conf")
            for problem in binder.config.problems.prefix(10) {
                disabled(menu, "   line \(problem.line): \(problem.error)")
            }
        }

        if !binder.lastRun.isEmpty {
            menu.addItem(.separator())
            disabled(menu, truncate(binder.lastRun, 60))
        }

        menu.addItem(.separator())
        add(menu, "Edit chords.conf…", #selector(editConfig(_:)), key: "e", mods: [.command])
        add(menu, "Show in Finder", #selector(revealConfig(_:)))
        add(menu, "Reload", #selector(reload(_:)), key: "r", mods: [.command])
        menu.addItem(.separator())
        disabled(menu, "Esc cancels a half-typed chord")
        add(menu, "Quit Chord", #selector(quit(_:)), key: "q", mods: [.command])
    }

    private func truncate(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    private func disabled(_ menu: NSMenu, _ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector,
                     key: String = "", mods: NSEvent.ModifierFlags = []) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = mods
        item.target = self
        menu.addItem(item)
        return item
    }
}
