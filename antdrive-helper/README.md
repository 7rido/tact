# Antdrive starter code

Two parts, matching the design doc:

- `antdrive-helper/`: Rust "eyes and hands" helper. JSON lines on stdin/stdout.
- `app/index.html`: the Claude artifact (installed as a desktop app). UI, agent loop, backends.

## Status of the helper

| Piece | State |
| --- | --- |
| JSON-lines loop, request ids, events, abort, busy guard | done |
| Permission preflight / request (AX, Screen Recording, Input Monitoring) | done |
| Actions in the Claude computer-use toolset vocabulary (`computer_toolset_20260801`): screenshot, zoom, left/right/middle/double/triple click, left_click_drag, mouse_move, mouse down/up, cursor_position, scroll, type, key, hold_key, wait; plus extensions set_value, open_app, open_url. Targets are `coordinate` (image pixels) or `element` (AX id). | done, untested on hardware |
| Batch semantics match the toolset: stop at the first failure, later actions get "Not executed: an earlier computer action in this turn failed."; a `screenshot` action ends the batch | done |
| Takeover guard (listen-only CGEventTap, tags our own events with kCGEventSourceUserData) | done, untested on hardware |
| Screenshot | interim `screencapture` + `sips`; milestone 2 swaps in ScreenCaptureKit |
| Accessibility element list (focused app + window walk, menu bar, 0.25 s per-app timeout, 4,000-node and 300 ms budgets, Electron/Chromium opt-in) | done, untested on hardware |
| set_value via AXValue, left_click on an element via AXPress (both fall back to real input); frontmost app and window | done, untested on hardware |
| On-device speech-to-text (stt_start/stt_stop) | returns `not_implemented`; milestone 5 |

It compiles cleanly (`cargo check --target aarch64-apple-darwin`, no warnings) but has not
been run on a Mac yet.

## Build and bundle (macOS)

```sh
cd antdrive-helper
cargo build --release
# Put it in an .app bundle so macOS privacy settings show "Antdrive Helper"
# with a stable identity, instead of a bare path.
APP=~/Applications/"Antdrive Helper.app"
mkdir -p "$APP/Contents/MacOS"
cp target/release/antdrive-helper "$APP/Contents/MacOS/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>dev.antdrive.helper</string>
  <key>CFBundleName</key><string>Antdrive Helper</string>
  <key>CFBundleExecutable</key><string>antdrive-helper</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Antdrive listens while you hold the talk key.</string>
</dict></plist>
PLIST
# Ad-hoc signature with a fixed identifier. Re-signing after every rebuild keeps the
# designated requirement stable, so permissions survive rebuilds.
codesign --force --sign - --identifier dev.antdrive.helper "$APP"
```

Smoke test from Terminal (grants go to Terminal in this case):

```sh
printf '%s\n' '{"id":1,"cmd":"hello"}' \
  '{"id":2,"cmd":"observe","args":{"max_side":1024}}' \
  '{"id":3,"cmd":"act","args":{"actions":[{"action":"left_click","coordinate":[512,20]}]}}' \
  | "$APP/Contents/MacOS/antdrive-helper"
```

## The app

Publish `app/index.html` as an artifact, declare
`{"desktop":{}, "sample":{"images":true}, "tts":{}, "dictation":{}}`, then use
"Install as app" from the artifact's menu in the Claude desktop app.
