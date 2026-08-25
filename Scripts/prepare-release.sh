#!/bin/bash
# Stamps Formula/pixel-pet.rb with your GitHub owner, a version, and the real
# sha256 of that tag's source tarball.
#
#   ./Scripts/prepare-release.sh <github-owner> <version> [repo-name]
#
# Run it AFTER pushing the tag, since it downloads the tarball GitHub generates:
#
#   git tag v1.0.0 && git push origin v1.0.0
#   ./Scripts/prepare-release.sh yourname 1.0.0

set -euo pipefail

if [ $# -lt 2 ]; then
  sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 1
fi

OWNER="$1"
VERSION="${2#v}"
REPO="${3:-pixel-pet}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FORMULA="$ROOT/Formula/pixel-pet.rb"

TARBALL_URL="https://github.com/$OWNER/$REPO/archive/refs/tags/v$VERSION.tar.gz"

echo "==> Fetching $TARBALL_URL"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

if ! curl --fail --location --silent --show-error "$TARBALL_URL" --output "$TMP/source.tar.gz"; then
  echo "error: could not download that tarball." >&2
  echo "       Push the tag first:  git tag v$VERSION && git push origin v$VERSION" >&2
  exit 1
fi

SHA="$(shasum -a 256 "$TMP/source.tar.gz" | cut -d' ' -f1)"
echo "==> sha256 $SHA"

# Rewrite the identity lines in place.
/usr/bin/sed -i '' \
  -e "s|homepage \".*\"|homepage \"https://github.com/$OWNER/$REPO\"|" \
  -e "s|url \".*\"|url \"$TARBALL_URL\"|" \
  -e "s|sha256 \".*\"|sha256 \"$SHA\"|" \
  -e "s|head \".*\", branch|head \"https://github.com/$OWNER/$REPO.git\", branch|" \
  "$FORMULA"

echo "==> Updated $FORMULA"
echo
grep -E '^\s+(homepage|url|sha256|head)' "$FORMULA"
echo
echo "Next: commit the formula, then anyone can install with"
echo "  brew tap $OWNER/pet https://github.com/$OWNER/$REPO"
echo "  brew install pixel-pet"
