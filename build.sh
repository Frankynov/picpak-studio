#!/bin/bash
# Builds PicPak Studio and assembles a double-clickable .app bundle.
# No Xcode required — just the Swift toolchain from the Command Line Tools.
#
#   ./build.sh            release, universal (Apple silicon + Intel)
#   ./build.sh debug      debug, this machine's architecture only — much faster
#
# `swift build --arch arm64 --arch x86_64` would be the obvious way to get a
# universal binary, but it routes through xcbuild, which ships only with full
# Xcode. Building each slice with --triple (in its own scratch folder) and joining
# them with lipo needs nothing but the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

CONFIG=${1:-release}
APP="build/PicPak Studio.app"

# The single source of truth for the app's version. Bump it here when releasing,
# and tag the release to match (v$APP_VERSION).
APP_VERSION="1.5"

DEPLOYMENT=14.0

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

if [ "$CONFIG" = "debug" ]; then
  echo "▸ Compiling (debug, native only)…"
  swift build -c debug
  cp "$(swift build -c debug --show-bin-path)/PicPakStudio" "$APP/Contents/MacOS/PicPak Studio"
else
  # One scratch folder per architecture. Swift 6.4's build system writes every
  # --triple's product to the same path, so a shared folder would leave the second
  # build overwriting the first — and lipo joining two copies of one architecture.
  SLICES=()
  for arch in arm64 x86_64; do
    echo "▸ Compiling (release, $arch)…"
    FOLDER=".build/universal-$arch"
    swift build -c release --triple "$arch-apple-macosx$DEPLOYMENT" --scratch-path "$FOLDER"
    SLICES+=("$(swift build -c release --triple "$arch-apple-macosx$DEPLOYMENT" --scratch-path "$FOLDER" --show-bin-path)/PicPakStudio")
  done

  echo "▸ Joining into a universal binary…"
  lipo -create "${SLICES[@]}" -output "$APP/Contents/MacOS/PicPak Studio"

  # Drop the debug map: it names every object file and source folder by its path on
  # the machine that built it, which has no business inside a published download.
  strip -S "$APP/Contents/MacOS/PicPak Studio"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>PicPak Studio</string>
  <key>CFBundleDisplayName</key><string>PicPak Studio</string>
  <key>CFBundleExecutable</key><string>PicPak Studio</string>
  <key>CFBundleIdentifier</key><string>com.picpak.studio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$APP_VERSION</string>
  <key>CFBundleVersion</key><string>$APP_VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>PicPak Studio</string>
  <key>NSAppTransportSecurity</key>
  <dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>NSLocalNetworkUsageDescription</key>
  <string>PicPak Studio sends posters to your Tesserae server on the local network.</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>PicPak Studio Project</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSItemContentTypes</key>
      <array><string>com.picpak.studio.document</string></array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key><string>PNG image</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.png</string></array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.picpak.studio.document</string>
      <key>UTTypeDescription</key><string>PicPak Studio Project</string>
      <key>UTTypeConformsTo</key><array><string>public.json</string></array>
      <key>UTTypeTagSpecification</key>
      <dict><key>public.filename-extension</key><array><string>picpak</string></array></dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

if [ -f Resources/AppIcon.icns ]; then
  cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

# Developer ID + hardened runtime when the certificate is in the keychain (then notarize with
# ../DeveloperID/notarize.sh); ad hoc otherwise.
SIGN_ID=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Developer ID Application/ && !found++ {print $2}')
if [ -n "$SIGN_ID" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP"
else
  codesign --force --sign - "$APP" 2>/dev/null || echo "  (ad-hoc signing skipped)"
fi
touch "$APP"

echo "▸ Done: $APP"
lipo -archs "$APP/Contents/MacOS/PicPak Studio" | sed 's/^/  architectures: /' 
