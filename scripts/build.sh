#!/bin/bash
# Builds build/Haskap.app. Signs with the "Haskap Local" certificate when it exists,
# so macOS keeps Haskap's permissions between builds.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Haskap
APP=build/Haskap.app; C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources"
cp .build/release/Haskap "$C/MacOS/Haskap"
if [ ! -f "$C/Resources/Haskap.icns" ]; then
  S=$(mktemp -d)/Haskap.iconset; mkdir -p "$S"
  "$C/MacOS/Haskap" --icon "$S/../full.png"
  for n in 16 32 128 256 512; do
    sips -z $n $n "$S/../full.png" --out "$S/icon_${n}x${n}.png" >/dev/null
    sips -z $((n*2)) $((n*2)) "$S/../full.png" --out "$S/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$S" -o "$C/Resources/Haskap.icns"
fi
cat > "$C/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.haskap.app</string>
<key>CFBundleName</key><string>Haskap</string>
<key>CFBundleExecutable</key><string>Haskap</string>
<key>CFBundleIconFile</key><string>Haskap</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Haskap listens only while you hold its shortcut.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Haskap turns your speech into text on this Mac.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
P
ID="-"; if security find-identity -p codesigning | grep -q '"Haskap Local"'; then ID="Haskap Local"; fi
codesign --force --options runtime --entitlements /dev/stdin -s "$ID" "$APP" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
P
echo "Built $APP (signed: $ID)"
