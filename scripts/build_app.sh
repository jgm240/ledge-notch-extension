#!/bin/sh
# Builds Ledge.app into ./build
set -eu
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Ledge.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Ledge" "$APP/Contents/MacOS/Ledge"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.ledge.app</string>
    <key>CFBundleName</key><string>Ledge</string>
    <key>CFBundleExecutable</key><string>Ledge</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Ledge shows your upcoming events.</string>
    <key>NSBluetoothAlwaysUsageDescription</key><string>Ledge shows your headphones' battery when they connect.</string>
    <key>NSDownloadsFolderUsageDescription</key><string>Ledge shows the progress of downloads and file copies.</string>
    <key>NSDesktopFolderUsageDescription</key><string>Ledge shows the progress of file copies.</string>
    <key>NSDocumentsFolderUsageDescription</key><string>Ledge shows the progress of file copies.</string>
    <key>NSCameraUsageDescription</key><string>Ledge uses the camera for the mirror, only while that tab is open.</string>
</dict>
</plist>
PLIST
mkdir -p "$APP/Contents/Resources"
cp Helper/nowplaying.pl assets/AppIcon.icns "$APP/Contents/Resources/"
clang -dynamiclib -fobjc-arc -O2 -framework Foundation -arch arm64 -arch arm64e -arch x86_64 \
    Helper/nowplaying.m -o "$APP/Contents/Resources/nowplaying.dylib"
codesign --force --sign - "$APP/Contents/Resources/nowplaying.dylib"
codesign --force --sign - "$APP"
echo "Built $APP"
