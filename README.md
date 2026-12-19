# Tact

**Talk, and it acts.** Tact is a voice and text assistant that works your Mac for you. You say or
type what you want ("open Safari and look up the weather", "put these files in a folder called
Taxes") and Tact looks at the screen, clicks, types and opens things the way you would. It asks
first before anything that sends, submits, pays or deletes, and you can answer by voice ("do it").

## How it is put together

| Folder | What it is |
| --- | --- |
| `app/index.html` | The page: UI, agent loop, voice commands, memory of tasks, schedules. Runs as a Claude artifact (installed as a desktop app) or inside Tact.app. |
| `antdrive-helper-swift/` | The Swift helper, Tact's eyes and hands: screen capture, accessibility, input, speech, the floating button, files, model calls with your own key. JSON lines on stdin/stdout. Also `Sources/TactApp`, the standalone Tact.app shell (WKWebView). |
| `planner/` | Notes the planner reads before every plan (general tips and per-app tips). |
| `tests/` | Smoke tests against stand-ins (`tests/run_smoke.sh` runs every scenario), helper probes, and live test scripts. |
| `antdrive-helper/` | The first Rust starter of the helper (kept for reference). |
| `testtarget/`, `probe/` | A test window and a probe page used by the tests. |

The project started under the name Antdrive, so bundle ids, folders (`~/.antdrive`) and the
helper's program name still say antdrive. That keeps macOS permissions and settings working.

## Build (macOS, Apple silicon, Xcode)

```sh
cd antdrive-helper-swift
./make-cert.sh     # once: a local code-signing certificate
./build.sh         # the helper -> ~/Applications
./build-app.sh     # standalone Tact.app -> .build/app/Tact.app
./make-dmg.sh      # optional: dist/Tact.dmg to share
```

Tact.app needs an API key for a model (Claude through the Claude Console, or DeepSeek, MiniMax or
another OpenAI-style provider). Type `add Claude key` in Tact's window; the key is stored in your
Keychain and only sent to that provider. Then type `allow permissions` and grant Accessibility,
Screen Recording and Input Monitoring. `dist-readme.txt` is the full setup guide for people you
share it with.

## Status

A personal project, used daily on one Mac with macOS 26. Not notarized. Things that have only run
against stand-ins are marked as such in the code and tests.
