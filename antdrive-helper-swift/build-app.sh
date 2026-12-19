#!/bin/sh
# Build Tact.app: Tact as an app of its own, with the helper and the page inside.
#   .build/app/Tact.app   (run ./build.sh first: the signed helper is taken from its staging folder)
# Signed inside-out with the same identity as the helper; the outer app has its own identifier.
set -eu
cd "$(dirname "$0")"
HELPER="$PWD/.build/stage/Antdrive Helper.app"
[ -d "$HELPER" ] || { echo "run ./build.sh first" >&2; exit 1; }
swift build -c release --product tact -Xswiftc -file-prefix-map -Xswiftc "$(cd .. && pwd)=/tact"
VERSION=$(sed -n 's/^let helperVersion = "\([0-9.]*\).*/\1/p' Sources/AntdriveHelper/Protocol.swift)
APP="$PWD/.build/app/Tact.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
cp .build/release/tact "$APP/Contents/MacOS/tact"
strip -S "$APP/Contents/MacOS/tact"
cp ../app/index.html "$APP/Contents/Resources/index.html"
[ -f "$PWD/.build/AppIcon.icns" ] && cp "$PWD/.build/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$HELPER" "$APP/Contents/Helpers/Tact Helper.app"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.antdrive.tact</string>
  <key>CFBundleName</key><string>Tact</string>
  <key>CFBundleDisplayName</key><string>Tact</string>
  <key>CFBundleExecutable</key><string>tact</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>A personal project, shared as it is.</string>
</dict></plist>
PLIST
SIGN_ID="${ANTDRIVE_SIGN_ID:-}"
if [ -z "$SIGN_ID" ] && security find-identity -p codesigning | grep -q "Antdrive Local Signing"; then SIGN_ID="Antdrive Local Signing"; fi
codesign --verify --strict --deep "$APP/Contents/Helpers/Tact Helper.app"
if ! perl -e 'alarm 180; exec @ARGV' codesign --force --sign "${SIGN_ID:--}" --identifier dev.antdrive.tact "$APP"; then
    echo "NOT BUILT: signing did not finish (a keychain question may be waiting for an answer)." >&2; exit 1
fi
codesign --verify --strict --deep "$APP"
codesign -dr - "$APP/Contents/Helpers/Tact Helper.app" 2>&1 | tail -1
codesign -dr - "$APP" 2>&1 | tail -1
echo "built $APP"
