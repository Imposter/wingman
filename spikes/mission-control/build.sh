#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
APP=build/WingmanSpike.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
swiftc -O main.swift -o "$APP/Contents/MacOS/WingmanSpike"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>dev.wingman.spike</string>
<key>CFBundleName</key><string>WingmanSpike</string>
<key>CFBundleExecutable</key><string>WingmanSpike</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
# Sign with SnapMark's self-signed dev identity when present, so the Accessibility grant survives rebuilds.
DEV_ID=$(/Users/eyazrehman/code/snapmark/scripts/setup-dev-cert.sh --print-identity 2>/dev/null || true)
if [ -n "$DEV_ID" ]; then
  codesign --force --sign "$DEV_ID" --keychain "$HOME/Library/Keychains/snapmark-dev.keychain-db" "$APP"
else
  codesign --force --sign - "$APP"
fi
echo "Built $APP"
