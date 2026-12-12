#!/bin/bash
# Builds "Auto Clicker.app" + AutoClicker.dmg into ./build. Pass --install to copy into /Applications.
set -euo pipefail
cd "$(dirname "$0")"

VERSION="1.2"
BUILD_NUMBER="3"
APP="build/Auto Clicker.app"

swift build -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/AutoClicker" "$APP/Contents/MacOS/AutoClicker"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleDisplayName</key><string>Auto Clicker</string>
  <key>CFBundleExecutable</key><string>AutoClicker</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIdentifier</key><string>com.noel.autoclicker</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>Auto Clicker</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Copyright © 2026. All rights reserved.</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP"

rm -f build/AutoClicker.dmg
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Auto Clicker" -srcfolder "$STAGE" -ov -format UDZO build/AutoClicker.dmg >/dev/null
rm -rf "$STAGE"
echo "Built $APP and build/AutoClicker.dmg"

if [[ "${1:-}" == "--install" ]]; then
  osascript -e 'quit app "Auto Clicker"' 2>/dev/null || true
  sleep 1
  rm -rf "/Applications/Auto Clicker.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/Auto Clicker.app"
fi
