# Packaging the Mac developer preview

[Download the published preview](https://github.com/diptobiswas/Barc/releases/tag/v0.1.7-prealpha.1) if you only want to try Barc.

Run these commands at the repository root on Apple silicon after [building the app](../../Docs/Guide.md#build-from-source). Use a build from the same revision as the source tree. The packaging script reads `.build/barc/app-path` and leaves the original app intact.

```sh
python3 -m venv .build/dmg-tools
.build/dmg-tools/bin/python3 -m pip install --only-binary=:all: dmgbuild==2.0.0 ds_store==1.3.4 mac_alias==2.2.4
PATH="$PWD/.build/dmg-tools/bin:$PATH" bash Tools/DMG/package.sh
```

The script makes a new temporary directory, copies the app there, omits the build host’s font cache and includes the Barc license. It verifies the Opus 1.6.1 source archive by SHA-256, builds Opus and the Go peer helper for macOS 15, then checks each executable’s architecture, deployment target and dynamic libraries. It signs the preview ad hoc, builds the drag-to-Applications disk image, verifies its checksum and checks the mounted app against the staged files. It prints the output directory and file name. It does not publish anything.

Each image has its own filesystem metadata. Compute and publish the SHA-256 for the exact DMG you distribute. The DMG and its checksum are siblings in the output directory. For a new version, review the pre-release suffix, download links and digest in the docs.

## Before distributing

- Test a copy from the mounted DMG in a temporary Applications folder. Verify the signature again with `codesign --verify --deep --strict`. Keep Finder flags off the signed app bundle.
- Run the [offscreen app checks](../../Docs/Guide.md#repeat-the-checks) against that copy in a separate test checkout. Its `.build/barc/app-path` should contain the directory holding the copied app. Keep `.build/barc/fonts.idx` available to the standalone renderer test.
- Check the download on every supported macOS version you have available. A passing signature check verifies the bundle’s integrity. It does not imply Gatekeeper acceptance. This build has no Developer ID signature or Apple notarization. See [Apple’s guidance](https://support.apple.com/en-us/102445).

The packaging toolchain was exercised on macOS 27.2.1 with Xcode 27.3, Python 3.12 and Go 1.25.6. The preview is for trusted test pages in disposable profiles only.
