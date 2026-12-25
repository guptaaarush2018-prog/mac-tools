import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Throw files into", selection: $model.theme) {
                    ForEach(Theme.allCases) { Label($0.name, systemImage: $0.symbol).tag($0) }
                }
                LabeledContent("Preview") {
                    Button("Test Toss") { model.testToss() }
                }
            }
            Section {
                Toggle("Sound effects", isOn: $model.soundOn)
                Slider(value: $model.volume, in: 0...1) { Text("Volume") }
                    .disabled(!model.soundOn)
            }
            Section {
                Toggle("Launch at login", isOn: $model.launchAtLogin)
                if model.loginStatus == .requiresApproval {
                    LabeledContent("macOS needs you to allow this first.") {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let error = model.loginError {
                    Text(error).foregroundStyle(.red)
                }
            } footer: {
                Text("TossFX needs no permissions. It notices when something lands in the Trash, but never opens, moves or deletes your files.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        // The user may have changed this in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshLoginStatus()
        }
    }
}

/// A plain window, because the SwiftUI Settings scene can open behind other apps
/// when the app has no Dock icon.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?

    func show(_ model: AppModel) {
        model.refreshLoginStatus()
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            new.title = "TossFX Settings"
            new.styleMask = [.titled, .closable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
