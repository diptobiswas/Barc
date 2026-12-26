#!/bin/bash
# Package a locally built, ad hoc signed preview without changing that build.
# Requires Xcode, Go, Python 3, dmgbuild and the usual Barc build outputs.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="$(cat .build/barc/app-path)/Barc.app"
codesign --verify --deep --strict "$app"
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
target=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = com.dipto.studio.barc
test "$target" = 15.0
command -v dmgbuild > /dev/null
stage=$(mktemp -d "${TMPDIR:-/tmp}/barc-dmg.XXXXXXXX")
echo "Work directory $stage"
image="Barc-$version-prealpha.1-macOS-arm64.dmg"
product="$stage/Barc.app"
ditto --norsrc --noextattr "$app" "$product"
contents="$product/Contents"
# Let the engine index the user's fonts at first launch.
mv "$contents/Resources/SystemFonts.idx" "$stage/host-fonts.idx"
cp -X LICENSE "$contents/Resources/Licenses/Barc.txt"

# Build the static codec for our deployment target. Homebrew bottles can
# target a newer OS, even when the enclosing app targets macOS 15.
export MACOSX_DEPLOYMENT_TARGET="$target" OPUS_ROOT="$stage/opus"
(
    cd "$stage"
    curl --fail --location --retry 2 --proto '=https' --proto-redir '=https' \
        https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.1.tar.gz -o opus.tar.gz
    echo '6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1  opus.tar.gz' | shasum -a 256 -c -
    tar -xf opus.tar.gz
    cd opus-1.6.1
    ./configure --prefix="$OPUS_ROOT" --enable-static --disable-shared --disable-extra-programs --disable-doc
    make -j3 install
    cp -X COPYING "$OPUS_ROOT/"
)
GOCACHE="$stage/go-cache" python3 Peer/build.py "$contents"
for binary in "$contents"/MacOS/Barc "$contents"/Helpers/{barc-peer,blood-browser}; do
    test "$(xcrun vtool -show-build "$binary" | awk '/minos/{print $2}')" = "$target"
    test "$(lipo -archs "$binary")" = arm64
    otool -L "$binary" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print; exit 1}'
done
codesign --force --sign - "$contents/Helpers/barc-peer"
codesign --force --sign - "$product"
codesign --verify --deep --strict "$product"

swiftc Tools/DMG/Backdrop.swift -o "$stage/draw"
"$stage/draw" "$stage" "$build"
dmgbuild -s Tools/DMG/settings.py -Dapp="$product" -Dbackground="$stage/Backdrop.png" Barc "$stage/$image"
cd "$stage"
hdiutil verify "$image"
mkdir mount
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$stage/mount" "$image"
trap 'hdiutil detach "$stage/mount"' EXIT
test "$(readlink mount/Applications)" = /Applications
codesign --verify --deep --strict mount/Barc.app
diff -qr Barc.app mount/Barc.app
shasum -a 256 "$image" | tee "$image.sha256"
echo "$stage/$image"
