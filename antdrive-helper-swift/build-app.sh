#!/bin/sh
# Build Tact.app: Tact as an app of its own, with the helper and the page inside.
#   .build/app/Tact.app   (run ./build.sh first: the signed helper is taken from its staging folder)
# Signed inside-out with the same identity as the helper; the outer app has its own identifier.
#
# TACT_PROFILE=claude makes a second install that keeps to itself, beside a plain Tact.app:
#   .build/app/Tact Claude.app, app id dev.antdrive.tact.claude, helper id dev.antdrive.helper.claude (so macOS
#   asks for its permissions once, apart), settings in ~/.tact-claude, logs in ~/Library/Logs/Tact Claude,
#   API keys under the Keychain service dev.antdrive.keys.claude. (TACT_NAME changes the shown name.)
set -eu
cd "$(dirname "$0")"
PROFILE="${TACT_PROFILE:-}"
case "$PROFILE" in ""|*[!a-z0-9]*) [ -z "$PROFILE" ] || { echo "TACT_PROFILE: lowercase letters and digits only" >&2; exit 1; } ;; esac
if [ -n "$PROFILE" ]; then
    NAME="${TACT_NAME:-Tact $(printf %s "$PROFILE" | cut -c1 | tr a-z A-Z)$(printf %s "$PROFILE" | cut -c2-)}"
    APP_ID="dev.antdrive.tact.$PROFILE"; HELPER_ID="dev.antdrive.helper.$PROFILE"
    EXTRA="  <key>TactDataFolder</key><string>.tact-$PROFILE</string>
  <key>TactLogsFolder</key><string>$NAME</string>
  <key>TactKeysService</key><string>dev.antdrive.keys.$PROFILE</string>"
else NAME="Tact"; APP_ID="dev.antdrive.tact"; HELPER_ID=""; EXTRA=""; fi
HELPER="$PWD/.build/stage/Antdrive Helper.app"
[ -d "$HELPER" ] || { echo "run ./build.sh first" >&2; exit 1; }
swift build -c release --product tact -Xswiftc -file-prefix-map -Xswiftc "$(cd .. && pwd)=/tact"
VERSION=$(sed -n 's/^let helperVersion = "\([0-9.]*\).*/\1/p' Sources/AntdriveHelper/Protocol.swift)
APP="$PWD/.build/app/$NAME.app"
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
  <key>CFBundleIdentifier</key><string>$APP_ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
$EXTRA
  <key>CFBundleExecutable</key><string>tact</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>A personal project, shared as it is.</string>
  <key>NSMicrophoneUsageDescription</key><string>Tact listens when you turn the microphone on.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Tact turns your voice into commands on this Mac.</string>
</dict></plist>
PLIST
SIGN_ID="${ANTDRIVE_SIGN_ID:-}"
if [ -z "$SIGN_ID" ] && security find-identity -p codesigning | grep -q "Antdrive Local Signing"; then SIGN_ID="Antdrive Local Signing"; fi
if [ -n "$HELPER_ID" ]; then   # the helper gets its own identity too, so its permissions are its own
    H="$APP/Contents/Helpers/Tact Helper.app"
    /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $HELPER_ID" -c "Set :CFBundleName $NAME Helper" "$H/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $NAME Helper" "$H/Contents/Info.plist" 2>/dev/null || true
    if ! perl -e 'alarm 180; exec @ARGV' codesign --force --sign "${SIGN_ID:--}" --identifier "$HELPER_ID" --preserve-metadata=entitlements,flags,runtime "$H"; then
        echo "NOT BUILT: signing did not finish (a keychain question may be waiting for an answer)." >&2; exit 1
    fi
fi
codesign --verify --strict --deep "$APP/Contents/Helpers/Tact Helper.app"
if ! perl -e 'alarm 180; exec @ARGV' codesign --force --sign "${SIGN_ID:--}" --identifier "$APP_ID" "$APP"; then
    echo "NOT BUILT: signing did not finish (a keychain question may be waiting for an answer)." >&2; exit 1
fi
codesign --verify --strict --deep "$APP"
codesign -dr - "$APP/Contents/Helpers/Tact Helper.app" 2>&1 | tail -1
codesign -dr - "$APP" 2>&1 | tail -1
echo "built $APP"
