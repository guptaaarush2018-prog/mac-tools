#!/bin/bash
# Installs the Skyline Neon theme across the Mac.
#   ./install.sh               everything: macos vscode cursor wpilib terminal zsh chrome godot dock wallpaper
#   ./install.sh vscode zsh    just some
#   ./install.sh --uninstall   put everything back the way it was
# Anything changed is backed up first, next to the original, as *.before-skyline-neon.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

SETTINGS="$HOME/Library/Application Support/Code/User/settings.json"
ZSHRC="$HOME/.zshrc"
MARK="# skyline-neon prompt"
CODE="$(command -v code || echo "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code")"
CURSOR_CLI="/Applications/Cursor.app/Contents/Resources/app/bin/cursor"
CURSOR_SETTINGS="$HOME/Library/Application Support/Cursor/User/settings.json"
DOCK_BACKUP="$HOME/Library/Preferences/com.apple.dock.plist.before-skyline-neon"
WALL_STORE="$HOME/Library/Application Support/com.apple.wallpaper/Store/Index.plist"
WALL_PNG="$HOME/Pictures/Skyline/skyline-night.png"
SKYLINE_BIN="$HOME/Applications/Skyline.app/Contents/MacOS/Skyline"
GODOT_SETTINGS="$(ls -t "$HOME/Library/Application Support/Godot"/editor_settings-4.*.tres 2>/dev/null | head -1 || true)"
# WPILib's own VS Code copies, as "<code cli>|<portable data folder>"
WPILIB=(
  "/Applications/WPILIB26-Engine.app/Contents/Resources/app/bin/code|$HOME/wpilib/2026/vscode/code-portable-data"
  "$HOME/wpilib/2027_alpha7/vscode/WPILIB27.app/Contents/Resources/app/bin/code|$HOME/wpilib/2027_alpha7/vscode/code-portable-data"
)

backup() { [[ -f "$1" && ! -f "$1.before-skyline-neon" ]] && cp "$1" "$1.before-skyline-neon" || true; }

build_vsix() {
  [[ -f "$TMP/skyline-neon.vsix" ]] && return
  mkdir -p "$TMP/vsix/extension"
  cp -R vscode/. "$TMP/vsix/extension/"
  cat > "$TMP/vsix/extension.vsixmanifest" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
  <Metadata>
    <Identity Language="en-US" Id="skyline-neon" Version="1.0.0" Publisher="aarushgupta" />
    <DisplayName>Skyline Neon</DisplayName>
    <Description xml:space="preserve">Neon night-city theme, matching the Skyline wallpaper.</Description>
    <Categories>Themes</Categories>
    <Properties><Property Id="Microsoft.VisualStudio.Code.Engine" Value="^1.70.0" /></Properties>
  </Metadata>
  <Installation><InstallationTarget Id="Microsoft.VisualStudio.Code" /></Installation>
  <Dependencies />
  <Assets><Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" /></Assets>
</PackageManifest>
XML
  cat > "$TMP/vsix/[Content_Types].xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension=".json" ContentType="application/json" /><Default Extension=".vsixmanifest" ContentType="text/xml" /></Types>
XML
  (cd "$TMP/vsix" && zip -qr "$TMP/skyline-neon.vsix" .)
}

# set_theme <settings.json>: selects the theme and keeps every other setting
set_theme() {
  backup "$1"
  python3 - "$1" <<'PY'
import json, os, sys
p = sys.argv[1]
s = json.load(open(p)) if os.path.exists(p) else {}
s["workbench.colorTheme"] = "Skyline Neon"
os.makedirs(os.path.dirname(p), exist_ok=True)
json.dump(s, open(p, "w"), indent=4)
PY
}

vscode() {
  build_vsix
  "$CODE" --install-extension "$TMP/skyline-neon.vsix" --force >/dev/null
  set_theme "$SETTINGS"
  echo "VS Code: Skyline Neon installed and selected"
}

cursor() {
  [[ -x "$CURSOR_CLI" ]] || { echo "Cursor: not installed, skipped"; return; }
  build_vsix
  "$CURSOR_CLI" --install-extension "$TMP/skyline-neon.vsix" --force >/dev/null
  set_theme "$CURSOR_SETTINGS"
  echo "Cursor: Skyline Neon installed and selected"
}

wpilib() {
  build_vsix
  for entry in "${WPILIB[@]}"; do
    cli="${entry%%|*}"; data="${entry#*|}"
    [[ -x "$cli" && -d "$data" ]] || continue
    "$cli" --extensions-dir "$data/extensions" --user-data-dir "$data/user-data" \
      --install-extension "$TMP/skyline-neon.vsix" --force >/dev/null
    set_theme "$data/user-data/User/settings.json"
    echo "WPILib $(basename "$(dirname "$(dirname "$data")")"): Skyline Neon installed and selected"
  done
}

macos() {
  # Pink accent (buttons, switches, sidebar icons, folder tint) and a magenta text
  # highlight in every native app: Messages, Notes, Finder, Music, System Settings...
  defaults write -g AppleInterfaceStyle Dark
  defaults write -g AppleAccentColor -int 6
  defaults write -g AppleHighlightColor -string "1.000000 0.521569 0.870588 Other"
  cat > "$TMP/notify.swift" <<'SW'
import Foundation
let c = DistributedNotificationCenter.default()
for n in ["AppleColorPreferencesChangedNotification", "AppleAquaColorVariantChanged", "AppleInterfaceThemeChangedNotification"] {
    c.postNotificationName(.init(n), object: nil, userInfo: nil, deliverImmediately: true)
}
SW
  swift "$TMP/notify.swift" >/dev/null 2>&1 || true
  echo "macOS: dark mode, pink accent, magenta highlight (apps already open pick it up when relaunched)"
}

chrome() {
  echo "Chrome: a theme from outside the Web Store has to be loaded by hand, once:"
  echo "  1. chrome://extensions, turn on Developer mode (top right)"
  echo "  2. Load unpacked, choose $HERE/chrome"
  printf '%s' "$HERE/chrome" | pbcopy && echo "  (that folder path is on your clipboard: press Cmd-Shift-G in the picker and paste)"
}

dock() {
  [[ -f "$DOCK_BACKUP" ]] || defaults export com.apple.dock "$DOCK_BACKUP"
  python3 dock/trim.py
  killall Dock
}

wallpaper() {
  # A still of Skyline at night as the static wallpaper, so the lock screen (and
  # anything that shows before Skyline starts) matches the live one.
  [[ -x "$SKYLINE_BIN" ]] || { echo "Wallpaper: Skyline.app not found, skipped"; return; }
  mkdir -p "$(dirname "$WALL_PNG")"
  "$SKYLINE_BIN" --render "$WALL_PNG" --hour 21.5 --seconds 10 --size "$(system_profiler SPDisplaysDataType | awk '/Resolution/{print $2"x"$4; exit}')" >/dev/null
  backup "$WALL_STORE"
  osascript -e "tell application \"System Events\" to tell every desktop to set picture to POSIX file \"$WALL_PNG\""
  echo "Wallpaper: Skyline night still set (shows on the lock screen)"
}

godot() {
  [[ -n "$GODOT_SETTINGS" ]] || { echo "Godot: no editor settings found, skipped"; return; }
  if pgrep -xq Godot; then echo "Godot: quit Godot first (it rewrites its settings on exit), then run ./install.sh godot"; return; fi
  backup "$GODOT_SETTINGS"
  python3 godot/apply.py "$GODOT_SETTINGS" >/dev/null
  echo "Godot: editor and script colors set"
}

terminal() {
  echo "Terminal: building profile…"
  swift terminal/make-profile.swift "$TMP/Skyline Neon.terminal" >/dev/null
  open "$TMP/Skyline Neon.terminal"            # imports it (and opens one window with it)
  sleep 2
  osascript <<'AS'
tell application "Terminal"
  set default settings to settings set "Skyline Neon"
  set startup settings to settings set "Skyline Neon"
  repeat with w in windows
    repeat with t in tabs of w
      set current settings of t to settings set "Skyline Neon"
    end repeat
  end repeat
end tell
AS
  echo "Terminal: Skyline Neon is the default profile (open windows switched too)"
}

zsh_prompt() {
  backup "$ZSHRC"
  if ! grep -qF "$MARK" "$ZSHRC" 2>/dev/null; then
    printf '\n%s\nsource "%s/zsh/skyline-prompt.zsh"\n' "$MARK" "$HERE" >> "$ZSHRC"
  fi
  echo "zsh: prompt added to ~/.zshrc (new shells pick it up)"
}

uninstall() {
  "$CODE" --uninstall-extension aarushgupta.skyline-neon >/dev/null 2>&1 || true
  [[ -f "$SETTINGS.before-skyline-neon" ]] && mv "$SETTINGS.before-skyline-neon" "$SETTINGS"
  [[ -f "$ZSHRC.before-skyline-neon" ]] && mv "$ZSHRC.before-skyline-neon" "$ZSHRC"
  [[ -x "$CURSOR_CLI" ]] && "$CURSOR_CLI" --uninstall-extension aarushgupta.skyline-neon >/dev/null 2>&1 || true
  [[ -f "$CURSOR_SETTINGS.before-skyline-neon" ]] && mv "$CURSOR_SETTINGS.before-skyline-neon" "$CURSOR_SETTINGS"
  for entry in "${WPILIB[@]}"; do
    cli="${entry%%|*}"; data="${entry#*|}"
    [[ -x "$cli" ]] && "$cli" --extensions-dir "$data/extensions" --user-data-dir "$data/user-data" \
      --uninstall-extension aarushgupta.skyline-neon >/dev/null 2>&1 || true
    f="$data/user-data/User/settings.json"
    [[ -f "$f.before-skyline-neon" ]] && mv "$f.before-skyline-neon" "$f"
  done
  [[ -n "$GODOT_SETTINGS" && -f "$GODOT_SETTINGS.before-skyline-neon" ]] && mv "$GODOT_SETTINGS.before-skyline-neon" "$GODOT_SETTINGS"
  [[ -f "$DOCK_BACKUP" ]] && defaults import com.apple.dock "$DOCK_BACKUP" && rm "$DOCK_BACKUP" && killall Dock
  [[ -f "$WALL_STORE.before-skyline-neon" ]] && mv "$WALL_STORE.before-skyline-neon" "$WALL_STORE" && killall WallpaperAgent 2>/dev/null
  defaults delete -g AppleAccentColor 2>/dev/null || true
  defaults delete -g AppleHighlightColor 2>/dev/null || true
  osascript -e 'tell application "Terminal" to set default settings to settings set "Basic"' \
            -e 'tell application "Terminal" to set startup settings to settings set "Basic"' >/dev/null 2>&1 || true
  echo "Restored VS Code, Cursor, WPILib and Godot settings, ~/.zshrc, Terminal's Basic profile and the macOS accent."
  echo "Chrome: remove Skyline Neon at chrome://extensions (or pick another theme)."
}

if [[ "${1:-}" == "--uninstall" ]]; then uninstall; exit 0; fi
parts=("$@"); [[ ${#parts[@]} -eq 0 ]] && parts=(macos vscode cursor wpilib terminal zsh chrome godot dock wallpaper)
for p in "${parts[@]}"; do
  case "$p" in
    vscode) vscode ;;
    terminal) terminal ;;
    zsh) zsh_prompt ;;
    macos|cursor|wpilib|chrome|godot|dock|wallpaper) "$p" ;;
    *) echo "unknown part: $p (macos vscode cursor wpilib terminal zsh chrome godot dock wallpaper)"; exit 1 ;;
  esac
done
