#!/bin/bash
# Builds PixelPet.app — a self-contained macOS app bundle.
#
#   ./Scripts/build-app.sh [output-directory] [--universal]
#
# Defaults to ./build. The Homebrew formula calls this, and so can you.
#
# `--universal` produces an arm64 + x86_64 binary. It is NOT the default, and that
# is deliberate: the Homebrew formula builds on the user's own machine, so a
# host-native build is both correct and half the time there. Universal only matters
# for a *prebuilt* artifact — a notarized DMG or an App Store upload — which has to
# run natively on Apple Silicon rather than under Rosetta.

set -euo pipefail

# Keep in step with the git tag. This read "2.0.0-dev" at tag v2.2.0, so every
# installed bundle reported the wrong version — which also breaks any future
# Sparkle appcast, since that compares CFBundleVersion to decide what is newer.
VERSION="2.2.0"
BUNDLE_ID="com.pixelpet.app"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${1:-$ROOT/build}"
APP="$OUT_DIR/PixelPet.app"

cd "$ROOT"

UNIVERSAL=0
for arg in "$@"; do
  [ "$arg" = "--universal" ] && UNIVERSAL=1
done

if [ "$UNIVERSAL" = "1" ]; then
  # Two passes and `lipo`, not `swift build --arch arm64 --arch x86_64`.
  #
  # The `--arch` form needs xcbuild, which ships only with full Xcode — on a
  # Command Line Tools machine it fails with "xcbuild executable ... does not
  # exist". `--triple` cross-compiles fine under the CLT, so building each slice
  # into its own scratch path and stitching them keeps this script working on the
  # toolchain the project actually targets (see CLAUDE.md: CLT, not full Xcode).
  #
  # The deployment target in each triple must track Package.swift's .macOS(.v14);
  # a mismatch here produces a binary that silently refuses to launch on 14.
  echo "==> Building release binary (universal: arm64 + x86_64)"
  swift build -c release --disable-sandbox --triple arm64-apple-macosx14.0  --scratch-path "$OUT_DIR/.build-arm64"
  swift build -c release --disable-sandbox --triple x86_64-apple-macosx14.0 --scratch-path "$OUT_DIR/.build-x86_64"
  BINARY="$OUT_DIR/.PixelPet-universal"
  lipo -create \
    "$OUT_DIR/.build-arm64/arm64-apple-macosx/release/PixelPet" \
    "$OUT_DIR/.build-x86_64/x86_64-apple-macosx/release/PixelPet" \
    -output "$BINARY"
else
  echo "==> Building release binary (host-native)"
  swift build -c release --disable-sandbox
  BINARY="$(swift build -c release --disable-sandbox --show-bin-path)/PixelPet"
fi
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
# Host-only on purpose: this runs here, now, to generate an iconset. Building it
# universal would double its build time for no benefit.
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
	<!-- Not a licence assertion. This said "MIT licensed" while the repo carried
	     no LICENSE file, so the claim shipped inside every installed bundle and
	     was false. See docs/LICENSING.md; update this string in the same commit
	     that activates a licence, not before. -->
	<key>NSHumanReadableCopyright</key>
	<string>Copyright © 2026 Yogin Parmar</string>
</dict>
</plist>
PLIST

# An unsigned bundle still needs a signature for macOS to run it cleanly.
# Ad-hoc signing costs nothing and needs no Apple Developer account.
echo "==> Ad-hoc signing"
# No `--deep`: deprecated for *signing* (it is a verification flag), and this
# bundle has no nested code for it to recurse into anyway. Hardened Runtime and
# `--timestamp` belong here too, but only once there is a Developer ID to sign
# with — ad-hoc signatures cannot be notarized. See docs/LAUNCH.md.
codesign --force --sign - "$APP"

# The universal staging artifacts are large and are not the deliverable.
rm -rf "$OUT_DIR/.build-arm64" "$OUT_DIR/.build-x86_64" "$OUT_DIR/.PixelPet-universal"

echo "==> Done: $APP  ($(lipo -archs "$APP/Contents/MacOS/PixelPet" 2>/dev/null || echo unknown))"
