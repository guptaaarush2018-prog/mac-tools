#!/bin/bash
# Builds Chord.app into ~/Applications. Run: ./build.sh [--run]
set -euo pipefail
cd "$(dirname "$0")"

# The source tree may live in an iCloud-synced folder, which stamps
# com.apple.FinderInfo onto the bundle and makes codesign refuse it. So the .app is
# always assembled outside iCloud and installed to ~/Applications.
APP="${HOME}/Applications/Chord.app"
rm -rf "$APP"
mkdir -p "${HOME}/Applications"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Chord</string>
  <key>CFBundleDisplayName</key><string>Chord</string>
  <key>CFBundleIdentifier</key><string>com.aarushgupta.chord</string>
  <key>CFBundleExecutable</key><string>Chord</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <!-- Menu-bar-only app: no Dock icon, no app switcher entry. -->
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>Chord</string>
</dict>
</plist>
PLIST

echo "Compiling…"
swiftc -swift-version 5 -O -target arm64-apple-macos13.0 \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/Chord" \
  -framework Cocoa -framework ApplicationServices -framework CoreGraphics

xattr -cr "$APP" 2>/dev/null || true

# Ad-hoc signature with a stable identifier keeps the Accessibility grant across
# rebuilds instead of asking for permission again every time.
codesign --force --sign - --identifier com.aarushgupta.chord "$APP" >/dev/null 2>&1 || \
  echo "warning: ad-hoc signing failed; you may need to re-grant Accessibility after each rebuild"

echo "Built $APP"

if [[ "${1:-}" == "--run" ]]; then
  pkill -x Chord 2>/dev/null || true
  open "$APP"
fi
