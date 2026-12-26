#!/bin/bash
# Local build inputs only. Nothing is placed on PATH or in Applications.
set -euo pipefail
cd "$(dirname "$0")"
out="$PWD/.build/barc"
mkdir -p "$out"
download() {
    curl --fail --location --retry 2 --proto '=https' --proto-redir '=https' "$1" -o "$2"
    echo "$3  $2" | shasum -a 256 -c -
}
if [[ ! -d "$out/sdk" && -z "${BLOOD_SDK:-}" ]]; then
    download https://github.com/anomalyco/blood/releases/download/v0.0.23/blood-0.0.23-macos-arm64.tar.gz "$out/sdk.tar.gz" f211878a859e2c230a952092a10b07979783afc18d68ab321f4ea927c3e34355
    mkdir "$out/sdk"
    tar -xzf "$out/sdk.tar.gz" -C "$out/sdk"
fi
if [[ ! -d .build/barc-engine ]]; then
    git clone --depth 1 --branch v0.1.1 https://github.com/context-dot-dev/blood-browser.git .build/barc-engine
fi
cache="$HOME/Library/Caches/BarcBuild"
if [[ ! -x "$cache/engine-sdk/blood" ]]; then
    mkdir -p "$cache/engine-sdk"
    if [[ -f "$out/sdk-021.tar.gz" ]] && echo "6e9ab48ee402bbec2d22ac5fcf414ab01d2fe5faec5a52c6204df1d299245f5a  $out/sdk-021.tar.gz" | shasum -a 256 -c -; then
        archive="$out/sdk-021.tar.gz"
    else
        archive="$cache/sdk-021.tar.gz"
        download https://github.com/anomalyco/blood/releases/download/v0.0.21/blood-0.0.21-macos-arm64.tar.gz "$archive" 6e9ab48ee402bbec2d22ac5fcf414ab01d2fe5faec5a52c6204df1d299245f5a
    fi
    tar -xzf "$archive" -C "$cache/engine-sdk"
fi
python3 Engine/build.py "$@"
