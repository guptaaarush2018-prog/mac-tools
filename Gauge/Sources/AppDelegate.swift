import Cocoa

/// One line in the "Top CPU" / "Top Memory" lists: a single process, or every
/// process belonging to one app when grouping is on.
struct Row {
    let name: String
    let cpu: Double
    let mem: UInt64
    let pids: [pid_t]
    let iconPath: String
}

enum BarMode: String, CaseIterable {
    case both = "CPU and memory", cpu = "CPU only", mem = "Memory only", icon = "Icon only"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let sampler = Sampler()
    private let queue = DispatchQueue(label: "gauge.sampler")
    private var timer: Timer?
    private var menuOpen = false

    private let rowsPerSection = 8
    private var cpuItems: [NSMenuItem] = []
    private var memItems: [NSMenuItem] = []
    private let cpuHeader = NSMenuItem()
    private let memHeader = NSMenuItem()
    private let swapHeader = NSMenuItem()
    private let groupItem = NSMenuItem(title: "Group Helpers by App", action: #selector(toggleGroup), keyEquivalent: "g")
    private let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
    private var modeItems: [NSMenuItem] = []
    private var iconCache: [String: NSImage] = [:]

    private let defaults = UserDefaults.standard
    private var grouped: Bool {
        get { defaults.object(forKey: "grouped") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "grouped") }
    }
    private var mode: BarMode {
        get { BarMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .both }
        set { defaults.set(newValue.rawValue, forKey: "mode") }
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "Gauge"
        statusItem.behavior = []          // can't be dragged off and removed by accident
        buildMenu()
        statusItem.menu = menu
        renderBar()
        tick()
        schedule(interval: 2)
    }

    private func schedule(interval: TimeInterval) {
        timer?.invalidate()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)   // keep ticking while the menu is open
        timer = t
    }

    private func tick() {
        queue.async { [weak self] in
            guard let self else { return }
            self.sampler.sample()
            let sys = self.sampler.system, procs = self.sampler.procs
            DispatchQueue.main.async { self.render(sys, procs) }
        }
    }

    // MARK: Menu bar title

    private var lastSystem = SystemSample()

    private func render(_ sys: SystemSample, _ procs: [ProcSample]) {
        lastSystem = sys
        renderBar()
        if menuOpen || cpuItems.first?.title.isEmpty == true { renderMenu(sys, procs) }
        latestProcs = procs
    }
    private var latestProcs: [ProcSample] = []

    private func renderBar() {
        guard let button = statusItem.button else { return }
        let sys = lastSystem
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        let dim: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                                                  .foregroundColor: NSColor.secondaryLabelColor,
                                                  .baselineOffset: 1]
        let s = NSMutableAttributedString()
        func add(_ text: String, _ attrs: [NSAttributedString.Key: Any]) {
            s.append(NSAttributedString(string: text, attributes: attrs))
        }
        let cpuColor: NSColor = sys.cpuTotal >= 85 ? .systemRed : sys.cpuTotal >= 60 ? .systemOrange : .labelColor
        // Pressure alone missed 2026-11-16: macOS ran out of swap and paused apps while it read "warning".
        let memColor: NSColor = sys.memState == .critical ? .systemRed : sys.memState == .strained ? .systemOrange : .labelColor
        let cpuText = String(format: "%.0f%%", sys.cpuTotal).leftPad(4)
        let memText = String(format: "%.1fG", Double(sys.memUsed) / 1_073_741_824).leftPad(5)

        switch mode {
        case .both:
            add("CPU ", dim); add(cpuText, [.font: font, .foregroundColor: cpuColor])
            add("  MEM ", dim); add(memText, [.font: font, .foregroundColor: memColor])
        case .cpu:
            add("CPU ", dim); add(cpuText, [.font: font, .foregroundColor: cpuColor])
        case .mem:
            add("MEM ", dim); add(memText, [.font: font, .foregroundColor: memColor])
        case .icon:
            break
        }
        if mode == .icon {
            button.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: "Gauge")
            button.attributedTitle = NSAttributedString()
        } else {
            button.image = nil
            button.attributedTitle = s
        }
        var tip = String(format: "CPU %.0f%%  ·  Memory %@ of %@  ·  swap %@", sys.cpuTotal,
                         fmtBytes(sys.memUsed), fmtBytes(sys.memTotal), fmtBytes(sys.swapUsed))
        if let why = sys.explanation { tip += "\n" + why }
        button.toolTip = tip
    }

    // MARK: Menu

    private func buildMenu() {
        menu.delegate = self
        menu.autoenablesItems = false
        for h in [cpuHeader, memHeader, swapHeader] { h.isEnabled = false }

        menu.addItem(cpuHeader)
        cpuItems = (0..<rowsPerSection).map { _ in processItem() }
        cpuItems.forEach(menu.addItem)
        menu.addItem(.separator())
        menu.addItem(memHeader)
        menu.addItem(swapHeader)
        memItems = (0..<rowsPerSection).map { _ in processItem() }
        memItems.forEach(menu.addItem)
        menu.addItem(.separator())

        groupItem.target = self
        menu.addItem(groupItem)

        let modeMenu = NSMenu()
        for m in BarMode.allCases {
            let item = NSMenuItem(title: m.rawValue, action: #selector(setMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = m.rawValue
            modeItems.append(item)
            modeMenu.addItem(item)
        }
        let modeParent = NSMenuItem(title: "Show in Menu Bar", action: nil, keyEquivalent: "")
        modeParent.submenu = modeMenu
        menu.addItem(modeParent)

        let am = NSMenuItem(title: "Open Activity Monitor", action: #selector(openActivityMonitor), keyEquivalent: "a")
        am.target = self
        menu.addItem(am)
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        let quit = NSMenuItem(title: "Quit Gauge", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)
        refreshToggles()
    }

    private func processItem() -> NSMenuItem {
        let item = NSMenuItem()
        let sub = NSMenu()
        for (title, sel) in [("Quit", #selector(quitProcess(_:))),
                             ("Force Quit", #selector(forceQuitProcess(_:))),
                             ("Show in Finder", #selector(revealProcess(_:)))] {
            let s = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            s.target = self
            sub.addItem(s)
        }
        item.submenu = sub
        return item
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuOpen = true
        refreshToggles()
        renderMenu(lastSystem, latestProcs)
        schedule(interval: 1)
    }

    func menuDidClose(_ menu: NSMenu) {
        menuOpen = false
        schedule(interval: 2)
    }

    private func renderMenu(_ sys: SystemSample, _ procs: [ProcSample]) {
        cpuHeader.attributedTitle = header(String(format: "CPU  %.0f%%", sys.cpuTotal),
            String(format: "user %.0f%% · system %.0f%% · %d cores", sys.cpuUser, sys.cpuSys,
                   ProcessInfo.processInfo.activeProcessorCount))
        let pressure = sys.pressure >= 4 ? "critical" : sys.pressure >= 2 ? "warning" : "normal"
        memHeader.attributedTitle = header("Memory  \(fmtBytes(sys.memUsed)) of \(fmtBytes(sys.memTotal))",
                                           "pressure \(pressure) · \(sys.memState.rawValue)")
        var detail = "compressed \(fmtBytes(sys.memCompressed)) · wired \(fmtBytes(sys.memWired)) · swap \(fmtBytes(sys.swapUsed))"
        if let why = sys.explanation { detail += "\n" + why }
        swapHeader.attributedTitle = NSAttributedString(string: detail, attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: sys.memState == .healthy ? NSColor.secondaryLabelColor : NSColor.systemOrange])

        let rows = makeRows(procs)
        fill(cpuItems, rows.sorted { $0.cpu > $1.cpu }, primaryIsCPU: true)
        fill(memItems, rows.sorted { $0.mem > $1.mem }, primaryIsCPU: false)
    }

    private func header(_ title: String, _ detail: String) -> NSAttributedString {
        let s = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
        s.append(NSAttributedString(string: "   " + detail, attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]))
        return s
    }

    private func makeRows(_ procs: [ProcSample]) -> [Row] {
        guard grouped else {
            return procs.map { Row(name: $0.name, cpu: $0.cpu, mem: $0.mem, pids: [$0.pid],
                                   iconPath: $0.appPath ?? $0.path) }
        }
        var byApp: [String: (cpu: Double, mem: UInt64, pids: [pid_t], icon: String)] = [:]
        for p in procs {
            let key = p.appPath ?? p.name
            var e = byApp[key] ?? (0, 0, [], p.appPath ?? p.path)
            e.cpu += p.cpu; e.mem += p.mem; e.pids.append(p.pid)
            byApp[key] = e
        }
        return byApp.map { key, e in
            let base = key.hasSuffix(".app") ? ((key as NSString).lastPathComponent as NSString).deletingPathExtension : key
            return Row(name: e.pids.count > 1 ? "\(base) (\(e.pids.count))" : base,
                       cpu: e.cpu, mem: e.mem, pids: e.pids, iconPath: e.icon)
        }
    }

    private func fill(_ items: [NSMenuItem], _ rows: [Row], primaryIsCPU: Bool) {
        let para = NSMutableParagraphStyle()
        para.tabStops = [NSTextTab(textAlignment: .right, location: 300),
                         NSTextTab(textAlignment: .right, location: 370)]
        let nameFont = NSFont.menuFont(ofSize: 13)
        let numFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        for (i, item) in items.enumerated() {
            guard i < rows.count else { item.isHidden = true; continue }
            let r = rows[i]
            item.isHidden = false
            var name = r.name
            if name.count > 34 { name = String(name.prefix(33)) + "…" }
            let cpu = String(format: "%.1f%%", r.cpu)
            let mem = fmtBytes(r.mem)
            let s = NSMutableAttributedString(string: name, attributes: [.font: nameFont, .paragraphStyle: para])
            let strong: [NSAttributedString.Key: Any] = [.font: numFont, .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            let weak: [NSAttributedString.Key: Any] = [.font: numFont, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]
            s.append(NSAttributedString(string: "\t" + cpu, attributes: primaryIsCPU ? strong : weak))
            s.append(NSAttributedString(string: "\t" + mem, attributes: primaryIsCPU ? weak : strong))
            item.attributedTitle = s
            item.image = icon(for: r.iconPath)
            item.representedObject = r.pids
            item.submenu?.items.forEach { $0.representedObject = (r.pids, r.iconPath) }
            item.toolTip = r.pids.count == 1 ? "PID \(r.pids[0])" : "\(r.pids.count) processes"
        }
    }

    private func icon(for path: String) -> NSImage {
        if let img = iconCache[path] { return img }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 16, height: 16)
        iconCache[path] = img
        return img
    }

    private func refreshToggles() {
        groupItem.state = grouped ? .on : .off
        loginItem.state = LoginItem.isEnabled ? .on : .off
        for item in modeItems { item.state = (item.representedObject as? String) == mode.rawValue ? .on : .off }
    }

    // MARK: Actions

    @objc private func toggleGroup() {
        grouped.toggle()
        refreshToggles()
        renderMenu(lastSystem, latestProcs)
    }

    @objc private func setMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = BarMode(rawValue: raw) { mode = m }
        refreshToggles()
        renderBar()
    }

    @objc private func toggleLogin() {
        do { try LoginItem.setEnabled(!LoginItem.isEnabled) }
        catch { alert("Couldn't change Launch at Login", error.localizedDescription) }
        refreshToggles()
    }

    @objc private func openActivityMonitor() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
    }

    @objc private func quitProcess(_ sender: NSMenuItem) { signal(sender, force: false) }
    @objc private func forceQuitProcess(_ sender: NSMenuItem) { signal(sender, force: true) }

    @objc private func revealProcess(_ sender: NSMenuItem) {
        guard let (_, path) = sender.representedObject as? ([pid_t], String) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func signal(_ sender: NSMenuItem, force: Bool) {
        guard let (pids, _) = sender.representedObject as? ([pid_t], String) else { return }
        var failed = 0
        for pid in pids {
            // Ask real apps to quit properly (they get to save); signal everything else.
            if let app = NSRunningApplication(processIdentifier: pid) {
                if force ? app.forceTerminate() : app.terminate() { continue }
            }
            if kill(pid, force ? SIGKILL : SIGTERM) != 0 { failed += 1 }
        }
        if failed > 0 {
            alert("Couldn't quit \(failed) of \(pids.count) process\(pids.count == 1 ? "" : "es")",
                  "They probably belong to the system or another user. Use Activity Monitor or `sudo kill`.")
        }
        tick()
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}

func fmtBytes(_ b: UInt64) -> String {
    let gb = Double(b) / 1_073_741_824
    if gb >= 1 { return String(format: "%.1f GB", gb) }
    return String(format: "%.0f MB", Double(b) / 1_048_576)
}

extension String {
    func leftPad(_ n: Int) -> String {
        count >= n ? self : String(repeating: "\u{2007}", count: n - count) + self   // figure space
    }
}
