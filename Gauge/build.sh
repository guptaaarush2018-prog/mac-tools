#!/bin/bash
# Builds Gauge.app into ~/Applications.
# Run: ./build.sh [--run] [--login]   (--login also makes it start at login)
set -euo pipefail
cd "$(dirname "$0")"

# The source tree may live in an iCloud-synced folder, which stamps
# com.apple.FinderInfo onto the bundle and makes codesign refuse it. So the .app is
# always assembled outside iCloud and installed to ~/Applications.
APP="${HOME}/Applications/Gauge.app"
rm -rf "$APP"
mkdir -p "${HOME}/Applications"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Gauge</string>
  <key>CFBundleDisplayName</key><string>Gauge</string>
  <key>CFBundleIdentifier</key><string>com.aarushgupta.gauge</string>
  <key>CFBundleExecutable</key><string>Gauge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <!-- Menu-bar-only app: no Dock icon, no app switcher entry. -->
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>Gauge</string>
</dict>
</plist>
PLIST

echo "Compiling…"
swiftc -swift-version 5 -O -target arm64-apple-macos13.0 \
  Sources/*.swift \
  -o "$APP/Contents/MacOS/Gauge" \
  -framework Cocoa

xattr -cr "$APP" 2>/dev/null || true

codesign --force --sign - --identifier com.aarushgupta.gauge "$APP" >/dev/null 2>&1 || \
  echo "warning: ad-hoc signing failed"

echo "Built $APP"

for arg in "$@"; do
  case "$arg" in
    --login) "$APP/Contents/MacOS/Gauge" --enable-login ;;
    --run)   pkill -x Gauge 2>/dev/null || true; open "$APP" ;;
  esac
done
