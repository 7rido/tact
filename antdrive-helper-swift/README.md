# Antdrive Helper (Swift)

The helper process for Antdrive, rewritten in Swift for first-class ScreenCaptureKit and
on-device speech. Same JSON-lines protocol as the Rust starter, plus:

- `watch {on, max_side}`: live screen stream with change events `screen_changed` / `screen_settled`.
- `observe` reads the newest streamed frame from memory and returns `changed_region` (image pixels).
- `act` waits for the screen to settle between actions instead of a fixed sleep (`settle_ms` per result).
- Escape pressed twice emits `stop_requested` and aborts a running batch.
- Re-execs itself with the responsibility disclaimed, so macOS asks for permissions for
  "Antdrive Helper", not Claude (`hello.permissions.disclaimed`). Set ANTDRIVE_NO_DISCLAIM=1 to skip.

Build: `./build.sh` (needs Xcode). Smoke test:

    printf '%s\n' '{"id":1,"cmd":"hello"}' '{"id":2,"cmd":"observe","args":{"max_side":0}}' '{"id":3,"cmd":"shutdown"}' \
      | "$HOME/Applications/Antdrive Helper.app/Contents/MacOS/antdrive-helper"
