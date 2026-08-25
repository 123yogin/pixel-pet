#!/bin/bash
# Builds PixelPet.app — a self-contained macOS app bundle.
#
#   ./Scripts/build-app.sh [output-directory]
#
# Defaults to ./build. The Homebrew formula calls this, and so can you.

set -euo pipefail

VERSION="2.0.0-dev"
BUNDLE_ID="com.pixelpet.app"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT/build}"
APP="$OUT_DIR/PixelPet.app"

cd "$ROOT"

echo "==> Building release binary"
swift build -c release --disable-sandbox

BINARY="$(swift build -c release --disable-sandbox --show-bin-path)/PixelPet"
if [ ! -f "$BINARY" ]; then
  echo "error: built binary not found at $BINARY" >&2
  exit 1
fi

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BINARY" "$APP/Contents/MacOS/PixelPet"
chmod +x "$APP/Contents/MacOS/PixelPet"

# Ship the sample assets so users have somewhere to look for the naming format.
if [ -d "$ROOT/Assets" ]; then
  cp -R "$ROOT/Assets" "$APP/Contents/Resources/Assets"
fi

echo "==> Generating icon from the pet's own sprites"
ICONSET="$OUT_DIR/PixelPet.iconset"
rm -rf "$ICONSET"
# Built by SwiftPM as a target, so it links the real PixelPetKit instead of a
# hand-listed subset of its files — that list broke silently as soon as the art
# pipeline grew a dependency.
"$(swift build -c release --disable-sandbox --show-bin-path)/IconGenerator" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/PixelPet.icns"
rm -rf "$ICONSET"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleName</key>
	<string>PixelPet</string>
	<key>CFBundleDisplayName</key>
	<string>Pixel Pet</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleExecutable</key>
	<string>PixelPet</string>
	<key>CFBundleIconFile</key>
	<string>PixelPet</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$VERSION</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<!-- No LSUIElement: the app wants a Dock tile so it can be quit from there.
	     Adding it back makes the app an accessory again, which removes the tile,
	     the Cmd-Tab entry, and the only Quit gesture most people look for. -->
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSSupportsAutomaticTermination</key>
	<false/>
	<key>NSHumanReadableCopyright</key>
	<string>MIT licensed</string>
</dict>
</plist>
PLIST

# An unsigned bundle still needs a signature for macOS to run it cleanly.
# Ad-hoc signing costs nothing and needs no Apple Developer account.
echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP"

echo "==> Done: $APP"
