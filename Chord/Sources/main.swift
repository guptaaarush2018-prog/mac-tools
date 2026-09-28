import Cocoa

// `Chord --list [file]` parses a config and prints it, so a chord's syntax can be
// checked from the terminal — and a new config checked before it is installed.
if let flag = CommandLine.arguments.firstIndex(of: "--list") {
    let path = CommandLine.arguments.count > flag + 1
        ? URL(fileURLWithPath: CommandLine.arguments[flag + 1]) : Paths.file
    let config: Config
    if path == Paths.file {
        config = Config.loadOrCreate()
    } else if let text = try? String(contentsOf: path, encoding: .utf8) {
        config = Config.parse(text)
    } else {
        FileHandle.standardError.write("cannot read \(path.path)\n".data(using: .utf8)!)
        exit(1)
    }
    print("config: \(path.path)")
    let width = config.bindings.map(\.display.count).max() ?? 0
    for binding in config.bindings {
        let chord = binding.display.padding(toLength: max(width, 1),
                                            withPad: " ", startingAt: 0)
        print("  \(chord)   \(binding.command)")
    }
    for problem in config.problems {
        FileHandle.standardError.write(
            "  line \(problem.line): \(problem.error)\n".data(using: .utf8)!)
    }
    exit(config.problems.isEmpty ? 0 : 1)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
