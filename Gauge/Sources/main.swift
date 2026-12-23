import Cocoa

// `Gauge --enable-login` / `--disable-login` toggle startup from the terminal.
let args = CommandLine.arguments
if args.contains("--enable-login") || args.contains("--disable-login") {
    do {
        try LoginItem.setEnabled(args.contains("--enable-login"))
        print("Launch at login: \(LoginItem.isEnabled ? "on" : "off")  (\(LoginItem.plistURL.path))")
        exit(0)
    } catch {
        FileHandle.standardError.write("error: \(error.localizedDescription)\n".data(using: .utf8)!)
        exit(1)
    }
}

// Only one copy in the menu bar.
let me = ProcessInfo.processInfo.processIdentifier
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
