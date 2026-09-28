# MacTask

A TinyTask-style input recorder for macOS that lives in the menu bar.

It records **everything** the system routes through the HID event stream and plays it
back with the original timing:

| Captured | Details |
|---|---|
| Keyboard | key down/up, auto-repeat, modifier (`flagsChanged`) transitions |
| Mouse / trackpad clicks | left, right, and other buttons; down, up, drag |
| Movement | cursor moves and drags, sampled at up to 120 Hz (toggleable) |
| Scrolling | wheel and two-finger trackpad scroll, incl. pixel-precise momentum |
| Gestures | pinch/magnify, rotate, swipe, smart-magnify, force-touch pressure |

Events are stored as serialized `CGEvent`s, so every field — subpixel deltas, phase
flags, scroll momentum — survives the round trip rather than being approximated.

## Build & install

```bash
./build.sh          # builds to ~/Applications/MacTask.app
./build.sh --run    # …and restarts it
```

The bundle is assembled outside the source tree because this folder is iCloud-synced,
and iCloud's extended attributes make `codesign` refuse the bundle. It's ad-hoc signed
with a stable identifier so macOS keeps your Accessibility grant across rebuilds.

## First run

macOS requires Accessibility permission to read and post input events. On first launch
MacTask shows an orange ⚠︎ in the menu bar and opens
**System Settings → Privacy & Security → Accessibility** — enable **MacTask** there.
No relaunch needed; the app notices the grant within a second and the icon turns into
a record button.

## Use

Click the menu bar icon, or use the global hotkeys:

| Action | Hotkey |
|---|---|
| Start / stop recording | `⌃⌥⌘R` (or `F9`) |
| Play / stop playback | `⌃⌥⌘P` (or `F10`) |
| Abort playback | `Esc` |

The F-key shortcuts only fire if "Use F1, F2, etc. as standard function keys" is on in
Keyboard settings; the `⌃⌥⌘` combos always work.

While recording, the menu bar shows elapsed time and a live event count. The menu
carries repeat count (1× … 100×, or until stopped), playback speed (0.25× … 8×),
whether to capture mouse movement, whether to restore the cursor afterwards, and
save/open for `.mactask` files.

## Notes

- The last recording is auto-saved to `~/Library/Application Support/MacTask/` and
  reloaded on launch.
- Replayed events are tagged with a marker in the event source's user-data field, so
  recording during playback never captures the app's own output.
- Any modifier still held when you stop recording is explicitly released at the end of
  the macro, and again after playback, so a macro can't leave ⌘ latched down.
- Gesture events replay reliably in apps that read them from the HID stream. A few
  apps that talk to the trackpad through higher-level touch APIs (`NSTouch`) will
  ignore synthesized pinch/rotate — that's a limitation of the OS, not the recorder.
- The event tap runs on its own high-priority thread. macOS disables a tap that
  responds too slowly; MacTask re-arms itself automatically if that happens.

## Layout

| File | Role |
|---|---|
| `Sources/InputTap.swift` | The always-on `CGEventTap`, its event mask, and gesture type constants |
| `Sources/Recorder.swift` | Buffers events with timestamps; movement throttling |
| `Sources/Player.swift` | Timed replay with speed, looping, cursor restore |
| `Sources/Macro.swift` | On-disk format (`.mactask`, JSON) and stats |
| `Sources/AppDelegate.swift` | Menu bar item, menu, hotkeys, permission handling |
