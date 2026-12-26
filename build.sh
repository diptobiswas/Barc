#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
OUT="$PWD/.build/barc"
mkdir -p "$OUT" "$HOME/Library/Developer/Barc/Builds"
sdk="${BLOOD_SDK:-$OUT/sdk}"
engine="$OUT/barc-browser"
notices="$OUT/../barc-engine"
[ "$("$sdk/blood" version | awk '{print $2}')" = 0.0.23 ]
python3 Engine/build.py --verify
[ "$(git -C "$notices" rev-parse HEAD)" = e10f75252b1e7b4317a4c102a86fdd6ffe5cbeb2 ]
"$sdk/blood" test
"$sdk/blood" build barc --release --emit staticlib --emit-header "$OUT/Barc.h" -o "$OUT/libBarc.a"
dir=$(mktemp -d "$HOME/Library/Developer/Barc/Builds/local.XXXXXX")
app="$dir/Barc.app"
D="$app/Contents"
mkdir -p "$D/MacOS" "$D/Helpers" "$D/Resources/Licenses"
python3 Peer/build.py "$D"
extras=()
if [ "${BARC_LAUNCH_TEST:-0}" = 1 ]; then
    extras+=(-D BARC_LAUNCH_TEST)
fi
if [ "${BARC_PAINT_TEST:-0}" = 1 ]; then
    extras+=(-D BARC_PAINT_TEST Tests/PaintCheck.swift)
fi
swiftc -whole-module-optimization -swift-version 5 "${OPT:--O}" -target arm64-apple-macos15.0 -import-objc-header "$OUT/Barc.h" Mac/*.swift ${extras[@]+"${extras[@]}"} "$OUT/libBarc.a" -o "$D/MacOS/Barc"
cp -X Info.plist "$D/"
xmllint --noout --valid Resources/Barc.sdef
cp -X Resources/*.js Resources/Barc.sdef "$D/Resources/"
if [[ ! -s "$OUT/Barc.icns" || Tools/Mark.swift -nt "$OUT/Barc.icns" ]]; then
    mkdir -p "$OUT/Barc.iconset"
    swiftc -O Tools/Mark.swift -o "$OUT/mark"
    "$OUT/mark" "$OUT/Barc.iconset"
    iconutil --convert icns "$OUT/Barc.iconset" --output "$OUT/Barc.icns"
fi
cp -X "$OUT/Barc.icns" "$D/Resources/"
cp -X "$OUT/engine-build.json" "$D/Resources/Engine.json"
cp -X "$OUT/fonts.idx" "$D/Resources/SystemFonts.idx"
cp -X "$engine" "$D/Helpers/blood-browser"
for file in LICENSE UNICODE-LICENSE.txt THIRD-PARTY.md pkg/fonts/OFL.txt packaging/blood-notices.md pkg/avif/NOTICE; do
    cp -X "$notices/$file" "$D/Resources/Licenses/"
done
cp -X Pi-LICENSE "$D/Resources/Licenses/Pi-for-Mac.txt"
cp -X "$sdk/LICENSE" "$D/Resources/Licenses/Blood.txt"
cp -X "$sdk/THIRD-PARTY-NOTICES.md" "$D/Resources/Licenses/"
codesign --force --sign - "$D/Helpers/blood-browser"
codesign --force --sign - "$D/Helpers/barc-peer"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=1 "$app"
if otool -L "$D/MacOS/Barc" "$D/Helpers/blood-browser" "$D/Helpers/barc-peer" | grep -Ei 'WebKit|Chromium|Cra Framework|Chrome|CEF\.framework'; then exit 1; fi
if [ "${BARC_PAINT_TEST:-0}" = 1 ]; then
    echo "$dir" > "$OUT/paint-path"
else
    echo "$dir" > "$OUT/app-path"
fi
echo "$app"
