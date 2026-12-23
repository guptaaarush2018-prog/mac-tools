# Skyline Neon

A neon night-city theme for macOS, VS Code, Cursor, WPILib, Terminal.app, Chrome, Godot and the zsh prompt, in the [Skyline](../Skyline) wallpaper's palette.

| | |
|---|---|
| background | deep night indigo `#140B2A` |
| keywords, cursor | neon magenta `#FF3CC8` |
| functions | neon cyan `#3CF0FF` |
| strings | lit-window yellow `#FFD078` |
| numbers, constants | sunset orange `#FF9E6E` |
| types | neon green `#82FF78` |
| properties | lavender `#B9A8FF` |
| comments | dusk purple `#6F63A6`, italic |

```bash
./install.sh                # everything
./install.sh vscode zsh     # just some of them
./install.sh --uninstall    # put everything back
```

The install script:

- **macOS** (`macos`): dark mode, the pink accent color and a magenta text highlight. Every native app uses them: Messages, Notes, Finder, Music, System Settings. Apps that were already open pick them up when relaunched.
- **Cursor and WPILib** (`cursor`, `wpilib`): the same extension as VS Code, installed into Cursor and into WPILib's own VS Code copies (2026 and 2027).
- **Chrome** (`chrome`): `chrome/` is a theme. Chrome only loads themes from outside the Web Store by hand: open chrome://extensions, turn on Developer mode, click Load unpacked and choose `chrome/`.
- **Dock** (`dock`): keeps the apps listed in `dock/trim.py`, adds ChatGPT, hides the recent-apps section and turns on auto-hide. Removed apps stay in Apps.
- **Wallpaper** (`wallpaper`): renders a Skyline night still at your screen's resolution to `~/Pictures/Skyline/` and sets it as the static wallpaper, so the lock screen matches.
- **Cursor:** macOS only lets System Settings change this. Go to Accessibility ▸ Display ▸ Pointer and set the outline to `#FF3CC8` and the fill to `#140B2A`.
- **Godot** (`godot`): sets the editor's base and accent colors and the script editor colors in `editor_settings-4.x.tres`. Quit Godot first, because it rewrites that file when it closes.
- **VS Code:** packages `vscode/` as an extension, installs it with `code --install-extension`, and sets `workbench.colorTheme`. The integrated terminal uses the same palette.
- **Terminal.app:** builds the "Skyline Neon" profile with `terminal/make-profile.swift` and makes it the default and startup profile. It also switches the windows you have open. The background is 90% opaque with blur, so the live wallpaper glows faintly behind the text.
- **zsh:** adds one `source` line to `~/.zshrc`. The prompt shows the folder in cyan, the git branch in magenta, a dot for uncommitted changes (yellow for unstaged, green for staged), and a `❯` that turns red after a failed command. The right side shows the time and the number of background jobs.

Before it changes a file, it saves a copy next to it as `*.before-skyline-neon`.

To change a color, edit `vscode/themes/skyline-neon.json` or `terminal/make-profile.swift`, then run `./install.sh` again.
