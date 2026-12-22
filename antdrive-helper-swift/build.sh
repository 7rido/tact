#!/bin/sh
# Build, bundle and sign "Antdrive Helper.app", then put it in ~/Applications.
#
# The bundle is put together and signed in a staging folder first. Only a bundle that signed and
# verified with the expected identity is copied over the installed one, so a signing prompt nobody
# answers (the keychain asking about the key) can never leave a half-signed helper installed.
# The stable bundle id and signing identity keep macOS permissions across rebuilds.
set -eu
cd "$(dirname "$0")"
# No build folder in the binaries: source paths become /tact, and debug notes are stripped (they
# name every object file by its full path, which holds the builder's user name).
swift build -c release -Xswiftc -file-prefix-map -Xswiftc "$(cd .. && pwd)=/tact"
APP="$HOME/Applications/Antdrive Helper.app"
STAGE="$PWD/.build/stage/Antdrive Helper.app"
rm -rf "$STAGE"; mkdir -p "$STAGE/Contents/MacOS"
cp .build/release/antdrive-helper "$STAGE/Contents/MacOS/antdrive-helper"
strip -S "$STAGE/Contents/MacOS/antdrive-helper"
cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.antdrive.helper</string>
  <key>CFBundleName</key><string>Tact Helper</string>
  <key>CFBundleDisplayName</key><string>Tact Helper</string>
  <key>CFBundleExecutable</key><string>antdrive-helper</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$(sed -n 's/^let helperVersion = "\([0-9.]*\).*/\1/p' Sources/AntdriveHelper/Protocol.swift)</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Tact listens when you turn the microphone on.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Tact turns your voice into commands on this Mac.</string>
</dict></plist>
PLIST
# The planner's notes ride inside the bundle; opened by hand, the helper copies them into place (Setup.swift).
mkdir -p "$STAGE/Contents/Resources"; cp -R ../planner "$STAGE/Contents/Resources/planner"
# Sign with the stable "Antdrive Local Signing" identity (make-cert.sh) when it exists, so
# permissions survive rebuilds; otherwise ad-hoc. ANTDRIVE_SIGN_ID overrides.
SIGN_ID="${ANTDRIVE_SIGN_ID:-}"
if [ -z "$SIGN_ID" ] && security find-identity -p codesigning | grep -q "Antdrive Local Signing"; then
    SIGN_ID="Antdrive Local Signing"
fi
# The keychain may ask whether codesign may use the key: wait up to 3 minutes for an answer.
if ! perl -e 'alarm 180; exec @ARGV' codesign --force --sign "${SIGN_ID:--}" --identifier dev.antdrive.helper "$STAGE"; then
    echo "NOT INSTALLED: signing did not finish (a keychain question may be waiting for an answer). The installed helper is unchanged." >&2
    exit 1
fi
codesign --verify --strict "$STAGE"
# ANTDRIVE_NO_INSTALL=1: stop here (a build for Tact.app or a release, leaving this Mac's helper alone),
# before the installed-identity check: nothing is installed, so another identity (an ad-hoc test build) loses nothing.
if [ -n "${ANTDRIVE_NO_INSTALL:-}" ]; then echo "staged $STAGE (not installed)"; exit 0; fi
NEW_REQ=$(codesign -dr - "$STAGE" 2>&1 | tail -1)
if [ -d "$APP" ] && [ -n "$SIGN_ID" ]; then
    OLD_REQ=$(codesign -dr - "$APP" 2>&1 | tail -1)
    if [ "$OLD_REQ" != "$NEW_REQ" ] && [ -z "${ANTDRIVE_ALLOW_NEW_IDENTITY:-}" ]; then
        echo "NOT INSTALLED: the new build's signing identity differs from the installed one, which would lose its macOS permissions." >&2
        echo "  installed: $OLD_REQ" >&2; echo "  new:       $NEW_REQ" >&2
        exit 1
    fi
fi
mkdir -p "$APP/Contents/MacOS"
# Copy then rename: a running helper keeps its old file instead of having it rewritten under it.
cp "$STAGE/Contents/MacOS/antdrive-helper" "$APP/Contents/MacOS/.antdrive-helper.new"
mv -f "$APP/Contents/MacOS/.antdrive-helper.new" "$APP/Contents/MacOS/antdrive-helper"
cp "$STAGE/Contents/Info.plist" "$APP/Contents/Info.plist"
rm -rf "$APP/Contents/Resources"; cp -R "$STAGE/Contents/Resources" "$APP/Contents/Resources"
rm -rf "$APP/Contents/_CodeSignature"; cp -R "$STAGE/Contents/_CodeSignature" "$APP/Contents/_CodeSignature"
codesign --verify --strict "$APP"
echo "$NEW_REQ"
echo "built $APP"
