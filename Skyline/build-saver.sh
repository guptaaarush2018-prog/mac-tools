#!/bin/bash
# Builds Skyline.saver (the city as a screen saver) into ~/Library/Screen Savers.
# Run: ./build-saver.sh   then pick Skyline in System Settings ▸ Screen Saver.
set -euo pipefail
cd "$(dirname "$0")"

SAVER="$HOME/Library/Screen Savers/Skyline.saver"
rm -rf "$SAVER"
mkdir -p "$SAVER/Contents/MacOS" "$SAVER/Contents/Resources"

cat > "$SAVER/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Skyline</string>
  <key>CFBundleDisplayName</key><string>Skyline</string>
  <key>CFBundleIdentifier</key><string>com.aarushgupta.skyline.saver</string>
  <key>CFBundleExecutable</key><string>Skyline</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSPrincipalClass</key><string>SkylineSaverView</string>
</dict>
</plist>
PLIST

echo "Compiling…"
# The view and scene come straight from the app's sources; only the wrapper is new.
swiftc -swift-version 5 -O -target arm64-apple-macos14.0 -module-name SkylineSaver \
  -emit-library -Xlinker -bundle \
  Sources/Pixels.swift Sources/Scene.swift Sources/SkylineView.swift Sources/Vitals.swift \
  Saver/SkylineSaverView.swift \
  -o "$SAVER/Contents/MacOS/Skyline" \
  -framework ScreenSaver -framework Cocoa -framework CoreLocation

xattr -cr "$SAVER" 2>/dev/null || true
codesign --force --sign - --identifier com.aarushgupta.skyline.saver "$SAVER" >/dev/null 2>&1 || \
  echo "warning: ad-hoc signing failed"

# The screen saver host caches loaded savers; quit it so the new build is used.
killall legacyScreenSaver 2>/dev/null || true
echo "Built $SAVER"
