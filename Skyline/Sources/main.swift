import Cocoa

let args = CommandLine.arguments

// `Skyline --enable-login` / `--disable-login` toggle startup from the terminal.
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

// `Skyline --render out.png [--hour 21.5] [--seconds 10] [--seed 95] [--size 1440x932]
//                         [--smog 0-1] [--busy 0-1] [--weather clear|cloudy|fog|rain|snow|storm] [--intensity 0-1]`
// draws one frame without a window: handy for previews and for checking the art.
if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
    func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
    let hour = Double(value("--hour") ?? "") ?? 21.5
    let seconds = Double(value("--seconds") ?? "") ?? 8
    let seed = UInt64(value("--seed") ?? "") ?? 95
    let dims = (value("--size") ?? "1440x932").split(separator: "x").compactMap { Double($0) }
    let view = SkylineView(frame: NSRect(x: 0, y: 0, width: dims[0], height: dims[1]), seed: seed)
    view.hourProvider = { hour }
    // Mood for previews: --smog 0.8 --busy 0.5 --weather rain --intensity 0.7
    var mood = Mood()
    mood.smog = Double(value("--smog") ?? "") ?? 0
    mood.busy = Double(value("--busy") ?? "") ?? 0
    mood.weather = WeatherKind.allCases.first { $0.rawValue.lowercased() == (value("--weather") ?? "clear") } ?? .clear
    mood.intensity = Double(value("--intensity") ?? "") ?? (mood.weather == .clear ? 0 : 1)
    view.scene.setMood(mood)
    var elapsed = 0.0
    while elapsed < seconds { view.step(dt: 1.0 / 60); elapsed += 1.0 / 60 }
    guard let image = view.still(size: CGSize(width: dims[0], height: dims[1])) else { exit(1) }
    try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
    let scene = view.scene
    print("wrote \(args[i + 1])  (\(scene.w)x\(scene.h) pixels, hour \(hour))")
    exit(0)
}

// Only one copy running.
let me = ProcessInfo.processInfo.processIdentifier
if let id = Bundle.main.bundleIdentifier,
   NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0.processIdentifier != me }) {
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
