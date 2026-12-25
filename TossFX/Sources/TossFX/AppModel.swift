import AppKit
import Observation
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
@Observable
final class AppModel {
    var theme: Theme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    var soundOn: Bool { didSet { defaults.set(soundOn, forKey: "soundOn") } }
    var volume: Double { didSet { defaults.set(volume, forKey: "volume") } }
    /// Lasts until the app quits, so it can't be left off by accident.
    var isPaused = false {
        didSet { isPaused ? watcher.stop() : watcher.start() }
    }
    /// macOS owns this setting, so read it back instead of storing a copy.
    private(set) var loginStatus = SMAppService.mainApp.status
    private(set) var loginError: String?

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let overlay = Overlay()
    @ObservationIgnored private let sounds = SoundPlayer()
    @ObservationIgnored private lazy var watcher = TrashWatcher { [weak self] paths in
        self?.toss(paths.prefix(TossScene.maxIconsPerToss).map { NSWorkspace.shared.icon(forFile: $0) })
    }

    init() {
        defaults.register(defaults: ["soundOn": true, "volume": 0.5])
        theme = defaults.string(forKey: "theme").flatMap(Theme.init) ?? .trashCan
        soundOn = defaults.bool(forKey: "soundOn")
        volume = defaults.double(forKey: "volume")
    }

    func start() { watcher.start() }

    func testToss() {
        toss([NSWorkspace.shared.icon(for: .plainText)])
    }

    private func toss(_ icons: [NSImage]) {
        overlay.toss(icons, theme: theme) { [weak self] cue in
            guard let self, soundOn, volume > 0 else { return }
            sounds.play(cue, volume: volume)
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { loginStatus == .enabled || loginStatus == .requiresApproval }
        set {
            loginError = nil
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                loginError = error.localizedDescription
            }
            refreshLoginStatus()
        }
    }

    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }
}
