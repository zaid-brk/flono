#!/bin/sh
set -eu
cd "$(dirname "$0")"
swift build -c release
name="Flono"
identifier=com.zaidbrk.FloatingNotes
if [ "${1:-}" = "--preview" ]; then
    name="Flono Preview"
    identifier=com.zaidbrk.FloatingNotes.preview
fi
qa=""
if [ "${1:-}" = "--capture-qa" ]; then
    name="Flono Capture QA"
    identifier=com.zaidbrk.FloatingNotes.captureQA
    qa="<key>FlonoQA</key><true/>"
fi
app=".build/$name.app"
if [ "${1:-}" = "--share" ]; then
    # Apart from the build for this Mac, which has another signature.
    share=".build/share/Flono"
    rm -rf .build/share
    app="$share/Flono.app"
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
cp "$(swift build -c release --show-bin-path)/Flono" "$app/Contents/MacOS/Flono.new"
mv "$app/Contents/MacOS/Flono.new" "$app/Contents/MacOS/Flono"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Flono</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleDisplayName</key><string>$name</string>
    <key>CFBundleIconFile</key><string>Flono.icns</string>
    <key>CFBundleIdentifier</key><string>$identifier</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSUIElement</key><true/>
    $qa
    <key>NSServices</key>
    <array><dict>
        <key>NSMenuItem</key><dict><key>default</key><string>New $name Note</string></dict>
        <key>NSMessage</key><string>capture</string>
        <key>NSPortName</key><string>$name</string>
        <key>NSSendTypes</key><array><string>public.utf8-plain-text</string><string>NSStringPboardType</string></array>
        <key>NSRequiredContext</key><dict/>
    </dict></array>
</dict>
</plist>
PLIST
if [ "${1:-}" = "--share" ]; then
    # A personal certificate would put its owner's email address in every copy.
    strip -S -x "$app/Contents/MacOS/Flono"
    codesign --force --sign - "$app"
    codesign --verify --strict "$app"
    cp "Assets/How to open Flono.html" "$share/"
    if grep -raqF "$HOME" "$share"; then echo "The copy holds a path from this Mac." >&2; exit 1; fi
    if codesign -dvv "$app" 2>&1 | grep -q "^Authority"; then echo "The copy is signed by a person." >&2; exit 1; fi
    ditto -c -k --norsrc --keepParent "$share" .build/share/Flono.zip
    echo ".build/share/Flono.zip"
    exit
fi
# A changing ad hoc signature invalidates macOS privacy approvals on every update.
identity="${CODESIGN_IDENTITY:-}"
if [ -z "$identity" ] && [ "$name" = Flono ]; then
    identities=$(security find-identity -v -p codesigning | awk '/"Apple Development: / {print $2}')
    count=$(printf '%s\n' "$identities" | awk 'NF {n++} END {print n+0}')
    case "$count" in
        1) identity="$identities" ;;
        0) echo "No Apple Development identity. Ad hoc builds may need new privacy approvals." >&2 ;;
        *) echo "Set CODESIGN_IDENTITY to choose an Apple Development identity." >&2; exit 1 ;;
    esac
fi
codesign --force --sign "${identity:--}" "$app"
codesign --verify --strict "$app"
