#!/usr/bin/env bash
set -euo pipefail

# Point the Homebrew cask at a released DMG: rewrite its version and sha256.
#
# Run after the GitHub release for VERSION is published (the cask URL must resolve).
#
# Usage:
#   ./scripts/update-cask.sh 1.3.2                       # Hash dist/Gridka-1.3.2.dmg, else download it
#   ./scripts/update-cask.sh 1.3.2 path/to/Gridka.dmg    # Hash the given DMG
#
# Then copy homebrew/Casks/gridka.rb to the ceesaxp/homebrew-tap repo.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
CASK="$PROJECT_DIR/homebrew/Casks/gridka.rb"
REPO_URL="https://github.com/Ceesaxp/gridka"

if [ $# -lt 1 ] || [ $# -gt 2 ] || [ "$1" = "--help" ] || [ "$1" = "-h" ]; then
    echo "Usage: $0 VERSION [DMG_PATH]"
    exit 1
fi

VERSION="$1"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Error: Invalid version format '$VERSION'. Expected X.Y.Z"
    exit 1
fi

DMG="${2:-$PROJECT_DIR/dist/Gridka-$VERSION.dmg}"
TMP_DIR=""
cleanup() { [ -n "$TMP_DIR" ] && rm -rf "$TMP_DIR"; }
trap cleanup EXIT

if [ ! -f "$DMG" ]; then
    if [ $# -eq 2 ]; then
        echo "Error: $DMG not found"
        exit 1
    fi
    URL="$REPO_URL/releases/download/v$VERSION/Gridka-$VERSION.dmg"
    echo "==> $DMG not found; downloading $URL"
    TMP_DIR="$(mktemp -d)"
    DMG="$TMP_DIR/Gridka-$VERSION.dmg"
    curl --fail --location --silent --show-error --output "$DMG" "$URL"
fi

if command -v shasum >/dev/null 2>&1; then
    SHA256="$(shasum -a 256 "$DMG" | awk '{print $1}')"
else
    SHA256="$(sha256sum "$DMG" | awk '{print $1}')"
fi

CURRENT_VERSION="$(sed -n 's/^  version "\(.*\)"$/\1/p' "$CASK")"

# Write through a temp file: BSD and GNU sed disagree on `sed -i`.
sed -e "s/^  version \".*\"$/  version \"$VERSION\"/" \
    -e "s/^  sha256 \".*\"$/  sha256 \"$SHA256\"/" \
    "$CASK" > "$CASK.tmp"
mv "$CASK.tmp" "$CASK"

grep -q "^  version \"$VERSION\"$" "$CASK" && grep -q "^  sha256 \"$SHA256\"$" "$CASK" || {
    echo "Error: failed to update $CASK"
    exit 1
}

echo "Cask: ${CURRENT_VERSION} -> ${VERSION}"
echo "sha256: ${SHA256}"
