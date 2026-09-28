import Foundation
import CoreGraphics

/// The four modifiers a binding can require, plus `fn`, which is special: macOS
/// sets it implicitly on the F-keys and arrows of every laptop keyboard, so it is
/// only ever *checked* when a binding names it. Requiring its absence would make
/// `f13 = …` impossible to press on this machine.
struct Mods: OptionSet, Hashable {
    let rawValue: Int
    static let shift   = Mods(rawValue: 1 << 0)
    static let control = Mods(rawValue: 1 << 1)
    static let option  = Mods(rawValue: 1 << 2)
    static let command = Mods(rawValue: 1 << 3)
    static let fn      = Mods(rawValue: 1 << 4)

    /// The ones whose *absence* is also significant.
    static let exclusive: Mods = [.shift, .control, .option, .command]

    static let aliases: [String: Mods] = [
        "shift": .shift, "⇧": .shift,
        "ctrl": .control, "control": .control, "^": .control, "⌃": .control,
        "alt": .option, "opt": .option, "option": .option, "⌥": .option,
        "cmd": .command, "command": .command, "⌘": .command,
        "fn": .fn,
        // The folder's existing convention: MacTask's hotkeys are ⌃⌥⌘-something.
        "hyper": [.control, .option, .command],
    ]

    init(rawValue: Int) { self.rawValue = rawValue }

    static func from(_ flags: CGEventFlags) -> Mods {
        var m: Mods = []
        if flags.contains(.maskShift) { m.insert(.shift) }
        if flags.contains(.maskControl) { m.insert(.control) }
        if flags.contains(.maskAlternate) { m.insert(.option) }
        if flags.contains(.maskCommand) { m.insert(.command) }
        if flags.contains(.maskSecondaryFn) { m.insert(.fn) }
        return m
    }

    var display: String {
        var s = ""
        if contains(.fn) { s += "fn" }
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

enum Keys {
    /// US virtual keycodes. Names are what a user would type in the config.
    static let byName: [String: Int64] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8,
        "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26,
        "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, "n": 45, "m": 46,
        "=": 24, "equal": 24, "-": 27, "minus": 27,
        "]": 30, "rightbracket": 30, "[": 33, "leftbracket": 33,
        "'": 39, "quote": 39, ";": 41, "semicolon": 41,
        "\\": 42, "backslash": 42, ",": 43, "comma": 43,
        "/": 44, "slash": 44, ".": 47, "period": 47, "`": 50, "grave": 50,
        "return": 36, "enter": 36, "tab": 48, "space": 49,
        "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "forwarddelete": 117, "help": 114, "home": 115, "end": 119,
        "pageup": 116, "pagedown": 121,
        "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97,
        "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
        "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79,
        "f19": 80, "f20": 90,
    ]

    static let byCode: [Int64: String] = {
        var out: [Int64: String] = [:]
        // Several names map to one code; keep the first, which is the canonical
        // one in the table above, so the menu shows "esc" not "escape".
        for (name, code) in byName where out[code] == nil || out[code]!.count > name.count {
            out[code] = name
        }
        return out
    }()

    static func display(_ code: Int64) -> String {
        let name = byCode[code] ?? "key\(code)"
        return name.count == 1 ? name.uppercased() : name
    }
}

/// One press: a keycode plus the modifiers held with it.
struct Step: Hashable {
    let code: Int64
    let mods: Mods

    /// Does a live keypress satisfy this step?
    ///
    /// Every required modifier must be down, and every *other* real modifier must
    /// be up — otherwise `⌘k` would fire on `⇧⌘k` too. `fn` sits outside that rule
    /// (see `Mods`), and caps lock and the numeric-pad bit are ignored entirely.
    func matches(code: Int64, flags: CGEventFlags) -> Bool {
        guard code == self.code else { return false }
        let live = Mods.from(flags)
        let required = mods.intersection(.exclusive)
        let forbidden = Mods.exclusive.subtracting(required)
        guard live.intersection(.exclusive) == required else { return false }
        if mods.contains(.fn) && !live.contains(.fn) { return false }
        return forbidden.intersection(live) == []
    }

    var display: String { mods.display + Keys.display(code) }

    /// Parses `ctrl-alt-cmd-g`, `⌃⌥⌘G`, `hyper-t`, `f13`, `cmd--` (cmd plus minus).
    static func parse(_ text: String) throws -> Step {
        var mods: Mods = []
        var rest = Substring(text)

        // Glyph modifiers are written without separators: ⌃⌥⌘G.
        while let first = rest.first, let m = Mods.aliases[String(first)] {
            mods.formUnion(m)
            rest = rest.dropFirst()
        }
        // Word modifiers are hyphen-separated. The final hyphen-piece is the key,
        // so `cmd--` leaves "-" as the key rather than an empty last piece.
        while let dash = rest.firstIndex(of: "-"), dash != rest.startIndex {
            let word = String(rest[rest.startIndex..<dash]).lowercased()
            guard let m = Mods.aliases[word] else { break }
            mods.formUnion(m)
            rest = rest[rest.index(after: dash)...]
        }

        let key = String(rest).lowercased()
        guard !key.isEmpty else { throw ConfigError.badChord(text, "no key") }
        guard let code = Keys.byName[key] else {
            throw ConfigError.badChord(text, "unknown key \"\(key)\"")
        }
        return Step(code: code, mods: mods)
    }
}
