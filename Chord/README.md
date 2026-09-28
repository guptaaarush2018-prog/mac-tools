# Chord

A menu-bar key binder for macOS. One line of config binds any key combination —
including multi-key chords — to any shell command.

MacTask already had to solve the hard parts of this: a session-wide event tap that
survives being disabled, and an ad-hoc signature stable enough that macOS keeps the
Accessibility grant across rebuilds. Chord is those parts, pointed at a config file
instead of two hardcoded hotkeys.

## Build & install

```bash
./build.sh          # builds to ~/Applications/Chord.app
./build.sh --run    # …and restarts it
```

## First run

macOS requires Accessibility permission to read the key stream. On first launch
Chord shows an orange ⚠︎ in the menu bar and opens
**System Settings → Privacy & Security → Accessibility** — enable **Chord** there.
No relaunch needed; it notices the grant within a second.

A starter `~/.config/chord/chords.conf` is written on first run.

## The config

```
chord = command
```

Everything after the first `=` goes to `/bin/sh`, so pipes, quotes, `&&` and
variables all work. Lines starting with `#` are comments.

```conf
hyper-t = open -a Terminal
⌃⌥⌘F    = open -a Finder ~/Downloads
cmd-shift-4 = screencapture -i -c
hyper-d = date | pbcopy

# A two-step chord: nothing fires until the second key.
hyper-g h = open https://github.com
hyper-g m = open https://mail.google.com

set chord-timeout 1500      # ms to wait for the next key of a chord
```

**Modifiers** attach to the key with hyphens — `ctrl` (`control`, `^`), `alt`
(`opt`, `option`), `cmd` (`command`), `shift`, `fn` — or are written as the glyphs
`⌃⌥⌘⇧` with no separator. `hyper` is shorthand for `ctrl-alt-cmd`, the same combo
MacTask uses. The last hyphen-piece is always the key, so `cmd--` is ⌘ plus minus.

**Keys** are letters, digits, punctuation (`[`, `;`, `/`, `` ` ``…), `f1`–`f20`, and
the named ones: `space`, `tab`, `return`, `esc`, `delete`, `forwarddelete`, `home`,
`end`, `pageup`, `pagedown`, `left`, `right`, `up`, `down`, `help`.

**Chords** are steps separated by spaces. While one is half-typed the menu bar shows
what you have pressed so far; `Esc` cancels it, and it expires on its own after
`chord-timeout`.

The file is re-read the moment you save it — no reload step.

## Checking a config

```bash
~/Applications/Chord.app/Contents/MacOS/Chord --list          # the live config
~/Applications/Chord.app/Contents/MacOS/Chord --list new.conf # one you haven't installed yet
```

It prints what parsed and, on stderr, what didn't — with line numbers. The menu
shows the same problems, so a typo is never silent.

Three mistakes are worth calling out because they are caught for you:

- **Duplicates.** The second binding of a combination is reported, not silently used.
- **Shadowing.** If `hyper-g` is bound *and* `hyper-g h` exists, the single-key one
  always wins and the chord could never fire. Chord says which line eats which.
- **Bad keys.** `ctrl-excape` names the line and the word it could not resolve.

## Notes

- Exactly matched: a binding for `⌘K` does not fire on `⇧⌘K`. Caps lock and the
  numeric-pad flag are ignored.
- `fn` is the exception. macOS sets it implicitly on the F-keys and arrows of a
  laptop keyboard, so it is only checked when a binding actually names it —
  otherwise `f13 = …` would be unpressable on this machine.
- A bound key is swallowed, so it never also reaches the app in front. So is a
  mistyped second press of a chord, which beeps instead of leaking a character
  into whatever you were typing.
- The tap runs on its own high-priority thread. macOS disables a tap that responds
  too slowly; Chord re-arms itself if that happens. The callback only does table
  lookups — commands are launched on a background queue, never on the tap thread.
- A command's exit status and first line of stderr land in the menu, so a binding
  that silently does nothing can be diagnosed without a terminal.
- Bindings are also clickable in the menu, which is a quick way to test one.

## Layout

| File | Role |
|---|---|
| `Sources/Keys.swift` | Keycode tables, modifier aliases, and what "matches" means |
| `Sources/Config.swift` | The config format, its errors, and the shadowing check |
| `Sources/Binder.swift` | The event tap, the chord state machine, running commands |
| `Sources/Watcher.swift` | Reload-on-save |
| `Sources/AppDelegate.swift` | Menu bar item, menu, permission handling |
