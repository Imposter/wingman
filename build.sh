#!/bin/bash
# Builds Wingman.app into ./build.
#
#   ./build.sh [--install] [--run]
#
# Environment:
#   WINGMAN_VERSION        marketing version, e.g. 0.2.0 (default: from Info.plist)
#   WINGMAN_BUILD          build number (default: 1)
#   WINGMAN_UNIVERSAL=1    build arm64 + x86_64 (requires full Xcode)
#   WINGMAN_SIGN_IDENTITY  codesign identity (default: the local "Wingman Development" identity)
set -euo pipefail
cd "$(dirname "$0")"

ARCH_FLAGS=()
if [ "${WINGMAN_UNIVERSAL:-0}" = "1" ]; then
  ARCH_FLAGS=(--arch arm64 --arch x86_64)
fi

swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/Wingman"

APP=build/Wingman.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Wingman"
# SwiftPM with the Command Line Tools can record the deployment target (14.0) as the SDK the app was
# built with, and macOS then keeps the app in its pre-Liquid Glass look: square buttons, opaque toolbars.
# Record the SDK it was really built with.
SDK_VERSION="$(xcrun --show-sdk-version 2>/dev/null || true)"
read -r MIN_OS RECORDED_SDK < <(otool -l "$APP/Contents/MacOS/Wingman" |
  awk '/LC_BUILD_VERSION/ { f = 1 } f && $1 == "minos" { m = $2 } f && $1 == "sdk" { print m, $2; exit }')
if [ -n "$SDK_VERSION" ] && [ -n "${RECORDED_SDK:-}" ] && [ "$RECORDED_SDK" != "$SDK_VERSION" ]; then
  vtool -set-build-version macos "$MIN_OS" "$SDK_VERSION" -replace \
    -output "$APP/Contents/MacOS/Wingman" "$APP/Contents/MacOS/Wingman"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ ! -f build/AppIcon.icns ] || [ scripts/make-icon.swift -nt build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
if [ -n "${WINGMAN_VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "${WINGMAN_VERSION#v}" "$APP/Contents/Info.plist"
fi
plutil -replace CFBundleVersion -string "${WINGMAN_BUILD:-1}" "$APP/Contents/Info.plist"

# Signing. Locally, every build is signed with the same self-signed "Wingman Development" identity
# (created on first build) so macOS keeps the Accessibility permission across rebuilds.
SIGN_FLAGS=(--force --options runtime)
SIGNED_WITH="ad-hoc"
if [ -n "${WINGMAN_SIGN_IDENTITY:-}" ] && [ "$WINGMAN_SIGN_IDENTITY" != "-" ]; then
  SIGN_FLAGS+=(--sign "$WINGMAN_SIGN_IDENTITY" --timestamp)
  SIGNED_WITH="$WINGMAN_SIGN_IDENTITY"
elif [ -z "${CI:-}" ] && [ "${WINGMAN_SIGN_IDENTITY:-}" != "-" ]; then
  if ! DEV_ID=$(scripts/setup-dev-cert.sh --print-identity); then
    scripts/setup-dev-cert.sh
    DEV_ID=$(scripts/setup-dev-cert.sh --print-identity || true)
  fi
  if [ -n "${DEV_ID:-}" ]; then
    SIGN_FLAGS+=(--sign "$DEV_ID" --keychain "$HOME/Library/Keychains/wingman-dev.keychain-db")
    SIGNED_WITH="Wingman Development"
  else
    echo "warning: couldn't set up the development certificate; signing ad-hoc" >&2
    SIGN_FLAGS+=(--sign -)
  fi
else
  SIGN_FLAGS+=(--sign -)
fi
codesign "${SIGN_FLAGS[@]}" "$APP" 2>&1 | grep -v "replacing existing signature" || true
codesign --verify --strict "$APP"
echo "Signed with: $SIGNED_WITH"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")
echo "Built $APP v$VERSION ($(lipo -archs "$APP/Contents/MacOS/Wingman"), $(du -sh "$APP" | cut -f1))"

for arg in "$@"; do
  case "$arg" in
    --install)
      pkill -x Wingman 2>/dev/null || true
      rm -rf /Applications/Wingman.app
      cp -R "$APP" /Applications/
      APP=/Applications/Wingman.app
      echo "Installed to $APP" ;;
    --run)
      pkill -x Wingman 2>/dev/null || true
      open "$APP" ;;
  esac
done
