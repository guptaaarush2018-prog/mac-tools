# Devlog

## 2026-12-24

Built milestones 1 to 4.

**Detection.** A probe app with no permissions was refused when it tried to open or list `~/.Trash`, but FSEvents still sent it events for each file, and `lstat` and `NSWorkspace.icon(forFile:)` worked on them too. So Full Disk Access isn't needed. The same probe showed that files on an iCloud-synced Desktop go to `~/Library/Mobile Documents/.Trash`, so we watch both folders.

FSEvents repeats events and reports moves in and out of the Trash the same way. `TrashFilter` checks that the item is there now and remembers its inode, so each arrival counts once.

**Overlay.** One panel per toss, closed afterwards. With the debug `--toss` flag, the app in front kept focus throughout, and CPU time didn't move over 8 seconds of idling.

**Bonfire.** `u_time` in SKShader stood still in the offscreen renderer, so the flames get their time through an attribute. `char` can't be a variable name in a shader because it's a Metal type.

**Tests.** With only the Command Line Tools, `swift test` can't find the Testing macros. `scripts/test.sh` passes the paths.

**White flash.** The overlay covered the whole screen in light grey for two frames (about 30 ms) before each toss, because an SKView is opaque until its first frame arrives. The panel now stays at zero alpha until the scene has run a few frames. To check, we recorded only TossFX's windows with ScreenCaptureKit and measured how much of the screen each frame covered.
