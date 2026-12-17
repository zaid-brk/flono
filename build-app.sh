#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build
app=".build/Floating Notes.app"
identifier=com.zaidbrk.FloatingNotes
if [ "${1:-}" = "--preview" ]; then
    app=".build/Pine Preview.app"
    identifier=com.zaidbrk.FloatingNotes.preview
fi
resources="$app/Contents/Resources"
icons=".build/Flono.iconset"
mkdir -p "$app/Contents/MacOS" "$resources" "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/Flono.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/Flono.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$resources/Flono.icns"
cp Assets/FlonoTemplate.svg "$resources/"
cp "$(swift build --show-bin-path)/FloatingNotes" "$app/Contents/MacOS/FloatingNotes.new"
mv "$app/Contents/MacOS/FloatingNotes.new" "$app/Contents/MacOS/FloatingNotes"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>FloatingNotes</string>
    <key>CFBundleName</key><string>Floating Notes</string>
    <key>CFBundleIconFile</key><string>Flono.icns</string>
    <key>CFBundleIdentifier</key><string>$identifier</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST
# A real identity lets macOS keep the Accessibility permission across rebuilds.
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
