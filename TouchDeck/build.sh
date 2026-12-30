#!/bin/zsh
# Builds TouchDeck.app and, with --install, copies it to ~/Applications and opens it.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/TouchDeck.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework CoreAudio -framework AudioToolbox -framework ServiceManagement \
  Sources/*.swift -o "$APP/Contents/MacOS/TouchDeck"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.touchdeck</string>
  <key>CFBundleName</key><string>TouchDeck</string>
  <key>CFBundleDisplayName</key><string>TouchDeck</string>
  <key>CFBundleExecutable</key><string>TouchDeck</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Sign with the local "TouchDeck Local Signing" certificate if it exists (made by
# make-cert.sh), so the Accessibility permission survives rebuilds. Otherwise sign ad hoc.
IDENTITY="-"
if security find-identity -v -p codesigning 2>/dev/null | grep -q "TouchDeck Local Signing"; then
  IDENTITY="TouchDeck Local Signing"
fi
codesign --force --sign "$IDENTITY" --identifier local.touchdeck "$APP"
echo "Built $APP (signed with: $IDENTITY)"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x TouchDeck 2>/dev/null || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/TouchDeck.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/TouchDeck.app
  echo "Installed to ~/Applications/TouchDeck.app and started it."
fi
