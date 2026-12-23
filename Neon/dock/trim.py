"""Trims the Dock to the apps in KEEP (in their current order) and adds the ones in ADD.
Run: python3 trim.py   then `killall Dock`. install.sh backs the Dock up first.
"""
import os
import plistlib
import subprocess
import urllib.parse

# Matched by app name. Anything else is removed from the Dock (it stays in Apps).
KEEP = {
    "Apps", "Google Chrome", "Messages", "Discord", "Phone", "Notes", "System Settings",
    "GitHub Desktop", "Terminal", "WPILIB26", "WPILIB27", "Visual Studio Code", "Music",
    "iPhone Mirroring", "BlueStacks", "zoom.us", "Roblox", "RobloxStudio",
}
# (app path, insert after this app)
ADD = [("/Applications/ChatGPT.app", "Google Chrome")]


def name(tile):
    url = tile.get("tile-data", {}).get("file-data", {}).get("_CFURLString", "")
    return os.path.basename(urllib.parse.unquote(url).rstrip("/")).removesuffix(".app")


def tile_for(path):
    return {"tile-type": "file-tile", "tile-data": {"file-data": {
        "_CFURLString": "file://" + urllib.parse.quote(path) + "/", "_CFURLStringType": 15}}}


raw = subprocess.run(["defaults", "export", "com.apple.dock", "-"], capture_output=True, check=True).stdout
dock = plistlib.loads(raw)
apps = [t for t in dock["persistent-apps"] if name(t) in KEEP]
for path, after in ADD:
    if os.path.exists(path) and all(name(t) != os.path.basename(path)[:-4] for t in apps):
        i = next((n + 1 for n, t in enumerate(apps) if name(t) == after), len(apps))
        apps.insert(i, tile_for(path))
removed = sorted({name(t) for t in dock["persistent-apps"]} - {name(t) for t in apps})
dock["persistent-apps"] = apps
dock["autohide"] = True
dock["show-recents"] = False
subprocess.run(["defaults", "import", "com.apple.dock", "-"], input=plistlib.dumps(dock), check=True)
print("Dock:", ", ".join(name(t) for t in apps))
print("Removed:", ", ".join(removed))
