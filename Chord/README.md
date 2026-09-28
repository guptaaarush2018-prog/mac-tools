# Chord

A lightweight menu-bar key binder for macOS.

Define a key combination — including multi-key chords — and bind it to any shell command with a single line of configuration.

Chord uses a system-wide event tap to capture keyboard input, automatically recovers if macOS disables the tap, and uses a stable ad-hoc signature so the Accessibility permission survives rebuilds.

## Features

- **Global key bindings** — Bind keys and key combinations system-wide.
- **Multi-key chords** — Trigger commands with sequences such as `hyper-g h`.
- **Any shell command** — Pipes, quotes, `&&`, variables, and other shell features work.
- **Live configuration** — Changes take effect as soon as the config file is saved.
- **Config validation** — Duplicate bindings, shadowed chords, and invalid keys are reported with line numbers.
- **Menu-bar interface** — View bindings, errors, and command results without opening a terminal.
- **Reliable event capture** — The event tap runs on its own high-priority thread and automatically re-arms if macOS disables it.

## Build & Install

```bash
./build.sh
```

Builds `Chord.app` to:

```text
~/Applications/Chord.app
```

To build and launch:

```bash
./build.sh --run
```

## First Run

Chord needs Accessibility permission to read keyboard events.

On first launch, an orange ⚠︎ appears in the menu bar and Chord opens:

**System Settings → Privacy & Security → Accessibility**

Enable **Chord** in the list.

You don't need to restart the app. Chord detects the permission within about a second.

A starter configuration is also created at:

```text
~/.config/chord/chords.conf
```

## Configuration

The basic syntax is:

```conf
chord = command
```

Everything after the first `=` is passed to `/bin/sh`, so shell features such as pipes, quotes, `&&`, and variables are supported.

Lines beginning with `#` are comments.

### Examples

```conf
hyper-t = open -a Terminal
⌃⌥⌘F = open -a Finder ~/Downloads
cmd-shift-4 = screencapture -i -c
hyper-d = date | pbcopy

# Two-step chords
hyper-g h = open https://github.com
hyper-g m = open https://mail.google.com

# Wait up to 1500 ms for the next chord key
set chord-timeout 1500
```

## Keys & Modifiers

### Modifiers

Modifiers can be written using names or macOS glyphs:

| Modifier | Aliases |
|---|---|
| Control | `ctrl`, `control`, `^`, `⌃` |
| Option | `alt`, `opt`, `option`, `⌥` |
| Command | `cmd`, `command`, `⌘` |
| Shift | `shift`, `⇧` |
| Function | `fn` |

Multiple glyph modifiers can be combined without separators:

```conf
⌃⌥⌘F = open -a Finder
```

`hyper` is shorthand for `ctrl-alt-cmd`. This is the same modifier combination used by MacTask.

The final hyphen-separated component is always treated as the key. For example:

```conf
cmd-- = echo "Command + minus"
```

### Keys

| Type | Keys |
|---|---|
| Letters and digits | `a`–`z`, `0`–`9` |
| Punctuation | `[`, `;`, `/`, `` ` ``, and others |
| Function keys | `f1`–`f20` |
| Whitespace & editing | `space`, `tab`, `return`, `esc`, `delete`, `forwarddelete` |
| Navigation | `home`, `end`, `pageup`, `pagedown` |
| Arrows | `left`, `right`, `up`, `down` |
| Other | `help` |

### Chords

A chord is a sequence of keys separated by spaces:

```conf
hyper-g h = open https://github.com
hyper-g m = open https://mail.google.com
```

When a chord is partially entered, the menu bar shows the keys pressed so far.

- `Esc` cancels the current chord.
- A chord automatically expires after `chord-timeout`.

The default timeout can be changed in the config:

```conf
set chord-timeout 1500
```

While waiting for the next key, Chord swallows the input so it doesn't accidentally reach the application you're using.

## Checking a Config

You can validate the currently installed configuration:

```bash
~/Applications/Chord.app/Contents/MacOS/Chord --list
```

Or validate a config file before installing it:

```bash
~/Applications/Chord.app/Contents/MacOS/Chord --list new.conf
```

Chord reports:

- Successfully parsed bindings
- Invalid entries
- Line numbers for errors
- Duplicate bindings
- Shadowed chords
- Unknown keys

The menu bar shows the same configuration errors, so mistakes never fail silently.

### Duplicate Bindings

If the same key combination is defined twice, Chord reports the duplicate instead of silently choosing one.

### Shadowed Chords

If both a single key and a longer chord use the same prefix:

```conf
hyper-g = echo "single"
hyper-g h = echo "chord"
```

the single-key binding wins, meaning the longer chord can never fire. Chord reports which binding shadows the other.

### Invalid Keys

Unknown keys are reported with both the line number and the invalid key name:

```text
ctrl-excape
     ^^^^^^ unknown key
```

## Behavior

### Exact Matching

Bindings must match exactly. For example:

```conf
cmd-k = ...
```

does not trigger when Shift is also held (`⇧⌘K`).

Caps Lock and the numeric keypad flag are ignored when matching.

### fn Key

`fn` is handled specially because macOS implicitly sets it for the F-keys and arrow keys on many laptop keyboards.

It is therefore only checked when a binding explicitly includes `fn`. Without this behavior, bindings such as:

```conf
f13 = ...
```

could become impossible to trigger on some keyboards.

### Input Consumption

A bound key is swallowed and does not reach the application in front.

The same applies to an incorrect second key while entering a chord. Instead of leaking the key into the active application, Chord consumes it and plays the system alert sound.

### Command Results

Command exit status and the first line of stderr are shown in the menu bar menu. This makes it possible to diagnose a command that fails without opening a terminal.

Bindings can also be clicked directly from the menu, providing a quick way to test them.

### Reliability

The event tap runs on its own high-priority thread.

macOS can disable an event tap if its callback takes too long to respond. Chord automatically re-arms the tap if this happens.

The tap callback only performs lightweight table lookups. Shell commands are launched asynchronously on a background queue, so command execution never blocks the event tap.

## Project Structure

| File | Purpose |
|---|---|
| `Sources/Keys.swift` | Keycode tables, modifier aliases, and matching rules |
| `Sources/Config.swift` | Configuration format, validation, errors, and shadowing detection |
| `Sources/Binder.swift` | Event tap, chord state machine, and command execution |
| `Sources/Watcher.swift` | Configuration reload on save |
| `Sources/AppDelegate.swift` | Menu bar UI, menu controls, and permission handling |

## Requirements

- macOS
- Accessibility permission

No additional runtime dependencies are required.
