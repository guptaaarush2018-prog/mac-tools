import AppKit
import SwiftUI
import TossCore
import UniformTypeIdentifiers

@main
enum Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--render"), args.count > i + 2, let theme = Theme(rawValue: args[i + 1]) {
            FrameRenderer.run(theme: theme, output: args[i + 2])
        } else if let i = args.firstIndex(of: "--export"), args.count > i + 1 {
            // Development aid: writes the app icon and every sound to a folder.
            let folder = URL(fileURLWithPath: args[i + 1])
            let icon = NSBitmapImageRep(cgImage: TrashCan.appIcon()).representation(using: .png, properties: [:])!
            try! icon.write(to: folder.appending(path: "icon.png"))
            for cue in SoundCue.allCases {
                try! SoundSynth.wav(cue.samples).write(to: folder.appending(path: cue.rawValue + ".wav"))
            }
        } else {
            TossFXApp.main()
        }
    }
}

struct TossFXApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("TossFX", systemImage: delegate.model.isPaused ? "pause.circle" : delegate.model.theme.symbol) {
            MenuContent(model: delegate.model, settings: delegate.settings)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    let settings = SettingsWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        // Development aid: play one toss right away.
        if CommandLine.arguments.contains("--toss") { model.testToss() }
    }
}

struct MenuContent: View {
    @Bindable var model: AppModel
    let settings: SettingsWindow

    var body: some View {
        Button("Test Toss") { model.testToss() }
        Divider()
        Picker("Theme", selection: $model.theme) {
            ForEach(Theme.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
        }
        .pickerStyle(.inline)
        Divider()
        Toggle("Sound", isOn: $model.soundOn)
        Toggle("Pause", isOn: $model.isPaused)
        Divider()
        Button("Settings…") { settings.show(model) }
            .keyboardShortcut(",")
        Button("Quit TossFX") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
