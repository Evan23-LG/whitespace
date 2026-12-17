#!/bin/bash
# Package the two fork editions and preserve the upstream DMG byte for byte.
set -euo pipefail
cd "$(dirname "$0")/.."
export WS_VERSION="${WS_VERSION:-0.7.1}"
mkdir -p releases
original="Whitespace-Original-0.7.dmg"
if [[ ! -f "releases/$original" ]]; then
    curl -fLsS --retry 3 https://github.com/zpphxd/whitespace/releases/download/v0.7/Whitespace-0.7.dmg -o "releases/$original.part"
    mv "releases/$original.part" "releases/$original"
fi
echo "493bfaea9d7185418ca717cb94720408c4f2880598367679a2eb89635d99b657  releases/$original" | shasum -a 256 -c -
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
assets=("$original")
for edition in lite bundled; do
    WS_EDITION="$edition" ./make_app.sh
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
        -srcfolder "$stage/$name" "releases/$output"
    hdiutil verify -quiet "releases/$output"
    assets+=("$output")
done
cd releases
shasum -a 256 "${assets[@]}" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
