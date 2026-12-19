#!/bin/bash
# Package the two fork editions for a single release, separate from older downloads.
set -euo pipefail
cd "$(dirname "$0")/.."
export WS_VERSION="${WS_VERSION:-0.1.0}"
export WS_CALENDAR_PREVIEW=0
out="releases/v$WS_VERSION"
mkdir -p "$out"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
assets=()
for edition in lite bundled; do
    WS_EDITION="$edition" ./make_app.sh
    test "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Whitespace.app/Contents/Info.plist)" = "$WS_VERSION"
    lipo -verify_arch arm64 Whitespace.app/Contents/MacOS/Whitespace
    if [[ "$edition" == lite ]]; then
        name=Lite
        test ! -e Whitespace.app/Contents/Resources/Xiaolai-Regular.ttf
    else
        name=Xiaolai
        cmp Resources/Xiaolai-Regular.ttf Whitespace.app/Contents/Resources/Xiaolai-Regular.ttf
    fi
    mkdir "$stage/$name"
    ditto Whitespace.app "$stage/$name/Whitespace.app"
    ln -s /Applications "$stage/$name/Applications"
    output="Whitespace-$name-$WS_VERSION.dmg"
    hdiutil create -quiet -ov -format UDZO -fs HFS+ -volname "Whitespace $name" \
        -srcfolder "$stage/$name" "$out/$output"
    hdiutil verify -quiet "$out/$output"
    assets+=("$output")
done
cd "$out"
shasum -a 256 "${assets[@]}" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
