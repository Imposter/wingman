#!/bin/bash
# Packages build/Wingman.app into a .zip and a drag-to-install .dmg in ./dist.
#   scripts/package.sh <version>
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: package.sh <version>}"
VERSION="${VERSION#v}"
APP=build/Wingman.app
DIST=dist
[ -d "$APP" ] || { echo "Missing $APP — run ./build.sh first" >&2; exit 1; }

rm -rf "$DIST"
mkdir -p "$DIST"

ZIP="$DIST/Wingman-$VERSION.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
DMG="$DIST/Wingman-$VERSION.dmg"
hdiutil create -volname "Wingman $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null

(cd "$DIST" && shasum -a 256 *.zip *.dmg > SHA256SUMS.txt)
echo "Packaged:"
ls -lh "$DIST"
