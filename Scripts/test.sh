#!/bin/bash
# Runs the test suite.
#
# Swift Testing ships inside the Command Line Tools but SwiftPM does not put it
# on the search or runtime paths when full Xcode is absent, so we supply them.
# With Xcode installed this is unnecessary — plain `swift test` works — but the
# flags are harmless there, so this script is the one entry point either way.

set -euo pipefail

DEV="$(xcode-select -p)"
FRAMEWORKS="$DEV/Library/Developer/Frameworks"
INTEROP="$DEV/Library/Developer/usr/lib"

if [ ! -d "$FRAMEWORKS/Testing.framework" ]; then
  # Full Xcode: Testing comes from the platform SDK, no extra paths needed.
  exec swift test "$@"
fi

exec swift test \
  -Xswiftc -F -Xswiftc "$FRAMEWORKS" \
  -Xlinker -F -Xlinker "$FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$FRAMEWORKS" \
  -Xlinker -rpath -Xlinker "$INTEROP" \
  "$@"
