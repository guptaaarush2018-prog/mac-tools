#!/bin/zsh
# Builds build/TossFX.app, signed ad hoc for use on this Mac.
# Pass "debug" for a quicker unoptimised build.
set -euo pipefail
cd "${0:A:h}/.."
config=${1:-release}
swift build -c $config
app=build/TossFX.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c $config --show-bin-path)/TossFX" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Built $PWD/$app"
