# Tact for Windows

The Windows port of Tact: the same page (`../app/index.html`), with Windows eyes and hands.

- `helper/` — `antdrive-helper.exe`, the Windows helper (Rust). It speaks the same stdin/stdout JSON
  protocol as the Mac helper: UI Automation, SendInput, GDI capture, Windows OCR, low-level hooks.
- `shell/` — `Tact.exe`, a WebView2 window that serves the page the same `desktop` API Tact.app does,
  and draws the floating button, highlights and guide marks.
- `page/windows-page.py` — patches the bundle's own copy of the page at build time so it knows it is
  on Windows (inert unless the helper says `os: "windows"`).
- `build.sh` — cross-compiles on a Mac (`rustup target add x86_64-pc-windows-gnu`, `brew install
  mingw-w64`) and puts the app together in `dist/Tact-Windows/` and a `.zip`.
- `PLAN.md` — what each part does, what was tested where, and what differs from the Mac.
- `windows-readme.txt` — the read-me that goes into the zip.

**Status:** everything is tested on a Mac (unit tests, the helper's stand-in backend, the shell and
page end to end) and cross-compiled for Windows, but it has not yet run on a Windows PC. The first
check on a PC is `look-only-check.ps1` in the zip (it only looks; it presses nothing).

Tests (on a Mac, from this folder):

```bash
cargo test --workspace
cargo build -p tact-helper -p tact-shell
python3 tests/protocol_smoke.py target/debug/antdrive-helper stub
python3 tests/page_patch_check.py
```
