#!/bin/bash
# Builds dist/Portify.app. Notifications and "Start at login" only work in the packaged app.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product Portify "$@"
bin="$(swift build -c release --show-bin-path "$@")"
app="${PORTIFY_APP:-dist/Portify.app}"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Portify" "$app/Contents/MacOS/Portify"
if [ -d "$bin/Portify_Portify.bundle" ]; then
    cp -R "$bin/Portify_Portify.bundle" "$app/Contents/Resources/"
fi
cat > "$app/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Portify</string>
    <key>CFBundleDisplayName</key><string>Portify</string>
    <key>CFBundleIdentifier</key><string>com.portify.app</string>
    <key>CFBundleExecutable</key><string>Portify</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.10.0</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
echo "Built $app"
