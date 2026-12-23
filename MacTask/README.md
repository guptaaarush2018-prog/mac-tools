# MacTask

A tiny [TinyTask](https://tinytask.net)-style input recorder for macOS that lives in the menu bar.

MacTask records events from macOS's HID event stream and replays them with their original timing.

## Features

| Input | Captured |
|---|---|
| Keyboard | Key down/up, auto-repeat, and modifier (`flagsChanged`) transitions |
| Mouse & trackpad | Left, right, and other buttons; clicks, drags, and releases |
| Cursor movement | Movement and drags, sampled at up to 120 Hz |
| Scrolling | Wheel and two-finger trackpad scrolling, including pixel-precise momentum |
| Gestures | Pinch/magnify, rotate, swipe, smart magnify, and force-touch pressure |

Events are stored as serialized `CGEvent`s, preserving details such as subpixel deltas, phase flags, and scroll momentum instead of approximating them during playback.

## Build & Install

```bash
./build.sh
```

Builds `MacTask.app` to:

```text
~/Applications/MacTask.app
```

To build and launch:

```bash
./build.sh --run
```

### Why the app is built outside the source tree

The project directory is iCloud-synced. iCloud's extended attributes can cause `codesign` to reject the app bundle, so the build script assembles the final bundle outside the source tree.

The app is ad-hoc signed with a stable bundle identifier so macOS preserves the Accessibility permission across rebuilds.

## First Run

MacTask needs Accessibility permission to read and post input events.

On first launch, an orange ⚠︎ appears in the menu bar and MacTask opens:

**System Settings → Privacy & Security → Accessibility**

Enable **MacTask** in the list.

You don't need to restart the app. MacTask detects the permission within about a second and changes the menu bar icon to the recording icon.

## Usage

Click the menu bar icon to access the controls, or use the global hotkeys:

| Action | Shortcut |
|---|---|
| Start / stop recording | `⌃⌥⌘R` or `F9` |
| Start / stop playback | `⌃⌥⌘P` or `F10` |
| Abort playback | `Esc` (normal playback only) |

> **Note:** `F9` and `F10` only work when **Use F1, F2, etc. keys as standard function keys** is enabled in macOS Keyboard settings. The `⌃⌥⌘` shortcuts always work.

### Recording

While recording, the menu bar displays:

- Elapsed recording time
- Live event count

The menu also provides controls for:

| Setting | Options |
|---|---|
| Playback repeat count | 1×–100×, or until stopped |
| Playback speed | 0.25×–8× |
| Play in Background | On / off (see below) |
| Mouse movement capture | On / off |
| Cursor restore | Return the cursor to its original position after playback |
| Files | Save and open `.mactask` files |

### Playing in the background

Turn on **Play in Background** to have a macro run in the apps you recorded it in while you work in another window. Your cursor and focused window are left alone.

While recording, MacTask notes the app, window, and control each event was aimed at. In background mode it presses buttons and menu items through Accessibility, and sends everything else directly to the app.

- **Re-record older macros.** Recordings made before this feature don't include their targets.
- **Keep the target window open.** It can be behind other windows or moved, but not minimized. If no window has the recorded title, the app's main window is used.
- **`Esc` goes to the app you're using.** Stop background playback with `⌃⌥⌘P`.
- **Typing goes to the app's last active field**, so start a macro by clicking the field you want.
- **Some steps need normal playback:** context and pop-up menus, trackpad gestures, the Dock, Spotlight, and menu bar icons. These are skipped. Steps MacTask knows it couldn't do are listed in the menu afterwards, and the icon changes to an exclamation mark.
- **Some apps ignore clicks, drags, or scrolling while unfocused**, and MacTask can't detect that. An app may also bring itself to the front. Try a macro once before relying on it.

## Notes & Limitations

- **Automatic saving:** The latest recording is automatically saved to `~/Library/Application Support/MacTask/` and restored when MacTask launches.
- **Playback isolation:** Replayed events are tagged in the event source's user-data field, preventing MacTask from recording its own playback output.
- **Modifier safety:** Any modifier keys still held when recording stops are explicitly released at the end of the macro. They are also released after playback, preventing keys such as ⌘ from becoming stuck.
- **Gesture compatibility:** Gesture events replay reliably in applications that consume them from the HID event stream. Some applications use higher-level `NSTouch` APIs instead and may ignore synthesized pinch or rotate gestures. This is an OS limitation.
- **Event tap reliability:** The event tap runs on its own high-priority thread. Because macOS disables taps that respond too slowly, MacTask automatically re-arms the tap if macOS disables it.

## Project Structure

| File | Purpose |
|---|---|
| `Sources/InputTap.swift` | `CGEventTap`, event mask, and gesture type constants |
| `Sources/Recorder.swift` | Event buffering, timestamps, and movement throttling |
| `Sources/Player.swift` | Timed playback, speed control, looping, and cursor restoration |
| `Sources/Background.swift` | Finding what events were aimed at, and background playback |
| `Sources/Macro.swift` | `.mactask` file format, JSON serialization, and recording statistics |
| `Sources/AppDelegate.swift` | Menu bar UI, menu controls, hotkeys, and permission handling |

## Requirements

- macOS
- Accessibility permission

No additional runtime dependencies are required.
