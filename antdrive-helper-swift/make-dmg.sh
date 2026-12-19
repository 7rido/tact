#!/bin/sh
# Make dist/Tact.dmg: Tact as one app, for someone else's Mac.
#
#   Tact.app             the app (run ./build.sh and ./build-app.sh first), with the helper and the page inside
#   Applications         a shortcut to drag it onto
#   Read me first.txt
#
# Nothing of this Mac's owner goes in: no settings, keys, notes, remembered tasks or logs. Those
# live in ~/.antdrive, ~/Library/Logs/Antdrive and the Keychain, and this script reads none of them.
set -eu
cd "$(dirname "$0")"
SRC="$PWD/.build/app/Tact.app"
[ -d "$SRC" ] || { echo "run ./build.sh and ./build-app.sh first" >&2; exit 1; }
codesign --verify --strict --deep "$SRC"
cmp -s "$SRC/Contents/Resources/index.html" ../app/index.html || { echo "the app holds an older page: run ./build-app.sh again" >&2; exit 1; }
OUT="$PWD/../dist"; DMG="$OUT/Tact.dmg"; TMP="$PWD/.build/dmg"
rm -rf "$TMP"; mkdir -p "$TMP" "$OUT"
cp -R "$SRC" "$TMP/Tact.app"
codesign --verify --strict --deep "$TMP/Tact.app"
ln -s /Applications "$TMP/Applications"
cp ../dist-readme.txt "$TMP/Read me first.txt"
# Nothing of the builder in the files: no home folder path, no user name.
if grep -rlaF "$HOME" "$TMP" | grep -q .; then echo "NOT MADE: a file holds this Mac's home folder path:" >&2; grep -rlaF "$HOME" "$TMP" >&2; exit 1; fi
if grep -rlaw "$(id -un)" "$TMP" | grep -q .; then echo "NOT MADE: a file holds this Mac's user name:" >&2; grep -rlaw "$(id -un)" "$TMP" >&2; exit 1; fi
rm -f "$DMG"
hdiutil create -volname "Tact" -srcfolder "$TMP" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
echo "made $DMG ($(du -h "$DMG" | cut -f1))"
