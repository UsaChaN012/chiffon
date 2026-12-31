#!/bin/bash
# Checks file permissions in a separate, really sandboxed test app. Usage: ./test-sandbox.sh [work dir]
set -uo pipefail
cd "$(dirname "$0")"
W=${1:-$(mktemp -d)}; mkdir -p "$W/pics" build
A="$W/SandboxTest.app"; mkdir -p "$A/Contents/MacOS"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 $(ls Sources/*.swift | grep -v main.swift) Tests/Sandbox/main.swift -o "$A/Contents/MacOS/SandboxTest" || exit 1
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.chiffon.sandboxtest</string><key>CFBundleExecutable</key><string>SandboxTest</string>
<key>CFBundleName</key><string>SandboxTest</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/>
<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeRole</key><string>Editor</string><key>LSHandlerRank</key><string>None</string>
<key>LSItemContentTypes</key><array><string>public.image</string><string>public.folder</string></array></dict></array></dict></plist>
P
codesign --force --sign - --entitlements Chiffon.entitlements "$A" || exit 1
for n in a b c; do sips -s format jpeg -z 256 256 build/icon.png --out "$W/pics/$n.jpg" >/dev/null; done
run() { : > "$W/$1.log"; open -n -W --stdout "$W/$1.log" --stderr "$W/$1.err" -a "$A" ${2:+"$2"} --args "$1" "$W/pics"; cat "$W/$1.log"; grep -q "^done" "$W/$1.log" || { echo "FAIL [$1] did not finish"; tail -5 "$W/$1.err"; }; }
run file "$W/pics/a.jpg"; run folder "$W/pics"; run restart ""
! grep -qs FAIL "$W"/*.log
