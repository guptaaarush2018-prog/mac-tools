#!/bin/zsh
# Runs the unit tests. With only the Command Line Tools installed, SwiftPM does
# not find the Testing macros and libraries by itself, so point it at them.
set -euo pipefail
cd "${0:A:h}/.."
flags=()
clt=/Library/Developer/CommandLineTools
if [[ "$(xcode-select -p)" == $clt ]]; then
  flags=(
    -Xswiftc -plugin-path -Xswiftc $clt/usr/lib/swift/host/plugins/testing
    -Xlinker -rpath -Xlinker $clt/Library/Developer/Frameworks
    -Xlinker -rpath -Xlinker $clt/Library/Developer/usr/lib
  )
fi
# Own build folder, so these flags don't force the app to rebuild.
swift test --scratch-path .build/tests "${flags[@]}" "$@"
