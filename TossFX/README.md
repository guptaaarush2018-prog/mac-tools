# TossFX

TossFX is a Mac menu bar app that plays a short animation when you delete a file. The file's icon pops up at your mouse and gets thrown into a trash can or a bonfire.

It's only decoration. TossFX notices when something lands in the Trash and draws on top of the screen, but it never opens, moves or deletes your files. The overlay ignores clicks, doesn't take focus, and goes away when the animation ends.

## Build and run

You need macOS 14 or later and either Xcode or the Command Line Tools.

    scripts/build-app.sh
    open build/TossFX.app

Trash a file and you should see it fly. The menu bar icon has the theme picker, sound, pause, a Test Toss button and Settings, which is where you'll find volume and launch at login. If you want it to launch at login, move the app to Applications first, because rebuilding replaces the copy in `build`.

`scripts/test.sh` runs the unit tests.

## Permissions

It doesn't need any. We expected to need Full Disk Access, but it turns out macOS still reports changes in the Trash to an app that isn't allowed to open or list it, and that's enough to know what arrived and which icon to show.

## How it works

`TrashWatcher` listens with FSEvents to `~/.Trash` and to `~/Library/Mobile Documents/.Trash`, which is where files go if they were in iCloud Drive (including Desktop and Documents, when those are synced). `TrashFilter` then drops the repeats, renames and Put Backs that FSEvents reports the same way as a deletion. `Overlay` opens a transparent panel on the screen with the mouse, and `TossScene` throws the icons into a `Prop`, either `TrashCan` or `Bonfire`. To add a theme, subclass `Prop` and add a case to `Theme`.

All the art is drawn in code and the sounds are synthesized, so the only asset file is the app icon.

To check an animation without watching the screen, this plays one offscreen and saves a contact sheet:

    build/TossFX.app/Contents/MacOS/TossFX --render bonfire sheet.png

## Known limits

- Finder's own delete animation and sound still play, since macOS doesn't let apps replace them.
- Files deleted from external drives go to a Trash folder on that drive, which TossFX doesn't watch yet.
- A file deleted from iCloud Drive on another device may set off the animation here when it syncs. I haven't tested this.
- Trashing many files at once throws the first six.

## Later ideas

Animations for emptying the Trash, downloads finishing, screenshots, and moving files.
