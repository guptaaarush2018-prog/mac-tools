import Foundation

enum ConfigError: Error, CustomStringConvertible {
    case badChord(String, String)
    case noSeparator
    case emptyCommand
    case emptyChord
    case duplicate(String)
    case shadowed(String, String)
    case unknownSetting(String)
    case badSetting(String, String)

    var description: String {
        switch self {
        case .badChord(let chord, let why): return "\"\(chord)\": \(why)"
        case .noSeparator: return "no \"=\" — a line is  chord = command"
        case .emptyCommand: return "nothing to run after the \"=\""
        case .emptyChord: return "nothing to bind before the \"=\""
        case .duplicate(let chord): return "\(chord) is already bound"
        case .shadowed(let chord, let by):
            return "\(chord) can never fire: \(by) runs first"
        case .unknownSetting(let name): return "unknown setting \"\(name)\""
        case .badSetting(let name, let value):
            return "\(name) needs a number, got \"\(value)\""
        }
    }
}

struct Binding {
    let steps: [Step]
    let command: String
    let line: Int
    var display: String { steps.map(\.display).joined(separator: " ") }
}

struct Problem {
    let line: Int
    let text: String
    let error: ConfigError
}

enum Paths {
    static let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/chord", isDirectory: true)
    static let file = dir.appendingPathComponent("chords.conf")
}

/// The parsed config: what to run, what went wrong, and how long a half-finished
/// chord waits for its next key.
struct Config {
    var bindings: [Binding] = []
    var problems: [Problem] = []
    var chordTimeout: TimeInterval = 1.5

    static let template = """
    # chord — bind any key combination to any shell command.
    #
    #   chord = command
    #
    # A chord is one or more presses separated by spaces. Modifiers are joined to
    # the key with hyphens (ctrl alt/opt cmd shift fn), or written as glyphs, and
    # "hyper" is shorthand for ctrl-alt-cmd — the same combo MacTask uses.
    #
    # Everything after the first "=" is handed to /bin/sh, so pipes, quotes,
    # variables and && all work.

    # set chord-timeout 1500      # ms to wait for the next key of a chord

    hyper-t = open -a Terminal
    ⌃⌥⌘F = open -a Finder ~/Downloads

    # A two-step chord: hyper-g, then a letter. Nothing fires until the second key.
    hyper-g h = open https://github.com
    hyper-g m = open https://mail.google.com

    # Anything a shell can do:
    hyper-d = date | pbcopy
    hyper-s = screencapture -i -c

    """

    static func loadOrCreate() -> Config {
        if !FileManager.default.fileExists(atPath: Paths.file.path) {
            try? FileManager.default.createDirectory(at: Paths.dir,
                                                     withIntermediateDirectories: true)
            try? template.write(to: Paths.file, atomically: true, encoding: .utf8)
        }
        let text = (try? String(contentsOf: Paths.file, encoding: .utf8)) ?? ""
        return parse(text)
    }

    static func parse(_ text: String) -> Config {
        var config = Config()
        var seen: [[Step]: String] = [:]

        for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
            let line = index + 1
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            if trimmed.hasPrefix("set ") {
                config.applySetting(trimmed, line: line)
                continue
            }
            guard let split = trimmed.firstIndex(of: "=") else {
                config.problems.append(Problem(line: line, text: trimmed,
                                               error: .noSeparator))
                continue
            }
            let lhs = trimmed[trimmed.startIndex..<split]
                .trimmingCharacters(in: .whitespaces)
            let command = trimmed[trimmed.index(after: split)...]
                .trimmingCharacters(in: .whitespaces)
            guard !lhs.isEmpty else {
                config.problems.append(Problem(line: line, text: trimmed,
                                               error: .emptyChord))
                continue
            }
            guard !command.isEmpty else {
                config.problems.append(Problem(line: line, text: trimmed,
                                               error: .emptyCommand))
                continue
            }
            do {
                let steps = try lhs.split(separator: " ").map { try Step.parse(String($0)) }
                guard !steps.isEmpty else { throw ConfigError.emptyChord }
                if let existing = seen[steps] {
                    _ = existing
                    throw ConfigError.duplicate(steps.map(\.display).joined(separator: " "))
                }
                seen[steps] = command
                config.bindings.append(Binding(steps: steps, command: command, line: line))
            } catch let error as ConfigError {
                config.problems.append(Problem(line: line, text: trimmed, error: error))
            } catch {
                config.problems.append(Problem(line: line, text: trimmed,
                                               error: .badChord(lhs, "\(error)")))
            }
        }
        config.flagShadowed()
        config.problems.sort { $0.line < $1.line }
        return config
    }

    /// A single-step binding that is also the prefix of a longer one wins the race
    /// and the longer one can never fire. Silently dropping it would be baffling,
    /// so say which line eats which.
    private mutating func flagShadowed() {
        let prefixes = Dictionary(bindings.map { ($0.steps, $0) },
                                  uniquingKeysWith: { first, _ in first })
        var survivors: [Binding] = []
        for binding in bindings {
            var shadow: Binding?
            for length in 1..<max(binding.steps.count, 1) {
                if let hit = prefixes[Array(binding.steps.prefix(length))] {
                    shadow = hit
                    break
                }
            }
            if let shadow {
                problems.append(Problem(line: binding.line, text: binding.display,
                                        error: .shadowed(binding.display,
                                                         "line \(shadow.line), \(shadow.display)")))
            } else {
                survivors.append(binding)
            }
        }
        bindings = survivors
    }

    private mutating func applySetting(_ line: String, line number: Int) {
        let parts = line.split(separator: " ").map(String.init)
        let name = parts.count > 1 ? parts[1] : ""
        guard name == "chord-timeout" else {
            problems.append(Problem(line: number, text: line,
                                    error: .unknownSetting(name)))
            return
        }
        guard parts.count >= 3, let ms = Double(parts[2]) else {
            problems.append(Problem(line: number, text: line,
                                    error: .badSetting(name, parts.count > 2 ? parts[2] : "")))
            return
        }
        chordTimeout = max(0.2, min(10.0, ms / 1000))
    }
}
