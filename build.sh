#!/bin/bash
# Builds build/Chiffon.app with the Command Line Tools only (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")"
APP=build/Chiffon.app
T=arm64-apple-macosx14.0
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/icon.iconset
swiftc -target $T Icon.swift -o build/icon & ICON=$!
swiftc -O -swift-version 5 -target $T Sources/*.swift -o "$APP/Contents/MacOS/Chiffon"
wait $ICON
build/icon build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/icon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Chiffon</string>
<key>CFBundleIdentifier</key><string>local.chiffon.app</string>
<key>CFBundleExecutable</key><string>Chiffon</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>th</string></array>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
<key>ITSAppUsesNonExemptEncryption</key><false/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Image</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Alternate</string>
<key>LSItemContentTypes</key><array><string>public.image</string><string>com.adobe.pdf</string><string>public.folder</string></array>
</dict></array>
</dict></plist>
P
codesign --force --sign - --entitlements Chiffon.entitlements "$APP"
echo "OK: $APP"
