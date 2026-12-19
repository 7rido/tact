#!/bin/bash
# Builds Tact for Windows on this Mac and puts it together in dist/Tact-Windows (and a .zip).
# Needs: rustup target x86_64-pc-windows-gnu, and mingw-w64 (brew install mingw-w64) as the linker.
# The page is taken read-only from the repository's last commit (never its working files):
#   TACT_REPO (default: the repository this folder is in), TACT_REF (default HEAD).
set -euo pipefail
cd "$(dirname "$0")"
REPO="${TACT_REPO:-$(git rev-parse --show-toplevel)}"; REF="${TACT_REF:-HEAD}"
T=x86_64-pc-windows-gnu
cargo test -q -p tact-helper >/dev/null
# No build folder or user name in the .exe files: panic messages carry source paths, so this Mac's
# home folder (cargo's crate cache) and this checkout are renamed.
export RUSTFLAGS="${RUSTFLAGS:-} --remap-path-prefix=$HOME=/home --remap-path-prefix=$(cd .. && pwd)=/tact"
cargo build -q --release --target $T
OUT=dist/Tact-Windows; rm -rf "$OUT"; mkdir -p "$OUT/helper" "$OUT/page"
cp target/$T/release/Tact.exe "$OUT/"
cp target/$T/release/antdrive-helper.exe "$OUT/helper/"
cp "$(find target/$T/release/build -path '*webview2-com-sys*/out/x64/WebView2Loader.dll' | head -1)" "$OUT/"
git -C "$REPO" archive "$REF" app | tar -x -C "$OUT/page" --strip-components=1
python3 page/windows-page.py "$OUT/page/index.html"   # the copy only: it learns it's on Windows
cp windows-readme.txt "$OUT/README.txt"; cp install-helper.ps1 "$OUT/"; cp tests/protocol_smoke.py tests/look-only-check.ps1 "$OUT/"
echo "page from commit $(git -C "$REPO" rev-parse --short "$REF")" > "$OUT/page/VERSION.txt"
if grep -rlaF "$HOME" "$OUT" | grep -q . || grep -rlaw "$(id -un)" "$OUT" | grep -q .; then
  echo "NOT ZIPPED: a file holds this Mac's home folder path or user name:" >&2; grep -rlaF -e "$HOME" -e "$(id -un)" "$OUT" >&2; exit 1
fi
( cd dist && rm -f Tact-Windows.zip && zip -qr Tact-Windows.zip Tact-Windows )
ls -la "$OUT" dist/Tact-Windows.zip
