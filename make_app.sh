#!/bin/bash
# Build Whitespace.app — a double-clickable, Dock-less menu-bar app bundle.
set -e
cd "$(dirname "$0")"

# Build once for both localized editions. The default includes Xiaolai.
EDITION="${WS_EDITION:-bundled}"
case "$EDITION" in
    lite|bundled) ;;
    *) echo "WS_EDITION must be lite or bundled" >&2; exit 2 ;;
esac
swift build -c release

APP="Whitespace.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp .build/release/Whitespace "$APP/Contents/MacOS/Whitespace"

# Bundled resources (hand-drawn Excalifont for exact Excalidraw text metrics).
[ -f Resources/Excalifont.ttf ] && cp Resources/Excalifont.ttf "$APP/Contents/Resources/"
cp Resources/Translations.json LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
if [ "$EDITION" = bundled ]; then
    cp Resources/Xiaolai-Regular.ttf Resources/Xiaolai-OFL.txt "$APP/Contents/Resources/"
fi
[ -f Resources/MagicCrayon.png ] && cp Resources/MagicCrayon.png "$APP/Contents/Resources/"

# App icon: generate AppIcon.icns from AppIcon.png (all required sizes).
ICON_PLIST=""
if [ -f AppIcon.png ]; then
    ICONSET="AppIcon.iconset"
    rm -rf "$ICONSET"; mkdir "$ICONSET"
    for s in 16 32 128 256 512; do
        sips -z $s $s AppIcon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null 2>&1
        d=$((s * 2))
        sips -z $d $d AppIcon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null 2>&1
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
    rm -rf "$ICONSET"
    ICON_PLIST="    <key>CFBundleIconFile</key>        <string>AppIcon</string>"
fi

WS_VERSION="${WS_VERSION:-0.7.1}"
WS_BUILD="${WS_BUILD:-8}"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>            <string>Whitespace</string>
    <key>CFBundleDisplayName</key>     <string>Whitespace</string>
    <key>CFBundleIdentifier</key>      <string>com.zachpowers.whitespace</string>
    <key>CFBundleVersion</key>         <string>${WS_BUILD}</string>
    <key>CFBundleShortVersionString</key><string>${WS_VERSION}</string>
    <key>CFBundlePackageType</key>     <string>APPL</string>
    <key>CFBundleExecutable</key>      <string>Whitespace</string>
    <key>LSMinimumSystemVersion</key>  <string>13.0</string>
    <key>LSUIElement</key>             <true/>
    <key>NSHighResolutionCapable</key> <true/>
    <key>WhitespaceEdition</key>        <string>${EDITION}</string>
${ICON_PLIST}
</dict>
</plist>
PLIST

# Never assume access to the upstream developer's signing identity.
if [ -n "${DEVID:-}" ]; then
    codesign --force --options runtime --sign "$DEVID" "$APP"
else
    codesign --force --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($EDITION)"
