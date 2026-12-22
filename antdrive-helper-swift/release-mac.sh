#!/bin/sh
# The Mac download for a release, made on the owner's Mac (GitHub's cloud builds Windows only), and put on
# that tag's GitHub release next to the Windows zip, so both come from the same version.
#
#   git checkout v0.16.3 && ./antdrive-helper-swift/release-mac.sh v0.16.3
#
# The tag must be checked out exactly, with nothing changed: the .dmg is built from that code only.
# Signed with this Mac's "Antdrive Local Signing" when it exists (as build.sh does), otherwise ad-hoc;
# not notarized. Installs nothing on this Mac. The release stays a DRAFT until it's published by hand.
set -eu
cd "$(dirname "$0")"
TAG="${1:?usage: ./release-mac.sh vX.Y.Z}"
REPO="${TACT_REPO:-7rido/tact}"
[ -z "$(git status --porcelain)" ] || { echo "NOT MADE: the working tree has changes; commit or stash them first" >&2; exit 1; }
[ "$(git rev-parse HEAD)" = "$(git rev-parse "$TAG^{commit}" 2>/dev/null)" ] || { echo "NOT MADE: check out $TAG first (git checkout $TAG)" >&2; exit 1; }
ANTDRIVE_NO_INSTALL=1 ./build.sh
./build-app.sh
./make-dmg.sh   # refuses if any file holds this Mac's home folder path or user name
DMG="../dist/Tact-${TAG#v}-mac.dmg"; mv ../dist/Tact.dmg "$DMG"
SUM=$(shasum -a 256 "$DMG" | cut -d' ' -f1)
ID=$(gh api "repos/$REPO/releases?per_page=100" --jq ".[] | select(.tag_name == \"$TAG\") | .id" | head -1)
if [ -z "$ID" ]; then
    gh release create "$TAG" "$DMG" --repo "$REPO" --draft --latest=false --title "Tact $TAG" \
        --notes "Tact for the Mac: $(basename "$DMG") (SHA-256 $SUM). Not notarized: the first time, open it from System Settings > Privacy & Security > Open Anyway."
    echo "made a draft release for $TAG with $(basename "$DMG")"
elif gh api "repos/$REPO/releases/$ID/assets" --jq '.[].name' | grep -qi '\.dmg$'; then
    echo "NOT UPLOADED: the $TAG release already has a Mac .dmg; it was left as it is" >&2; exit 1
else
    gh release upload "$TAG" "$DMG" --repo "$REPO"
    echo "added $(basename "$DMG") (SHA-256 $SUM) to the $TAG release"
fi
