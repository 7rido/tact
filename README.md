# Tact

**Talk, and it acts.** Say "Hey Tact" and what you want, and Tact does it on your Mac: clicking,
typing and opening apps the way you would. You can type a task instead of saying it. Tact asks
first before anything that sends, submits, deletes or pays, and you can answer by voice.

<p align="center">
  <img src="app/images/task.gif" width="392" alt="Tact's floating button: waiting, listening to &quot;Open Safari and look up the weather&quot;, working through three steps, then done with the answer.">
  <br><em>Say it, and it happens: Tact listens, works through the steps, and tells you the result.</em>
</p>

Tact runs two ways: as **Tact.app**, a Mac app of its own that uses your own API key (the way
for everyone), or as a Claude artifact inside the Claude desktop app, with Claude built in. The
artifact route only works for an artifact in your own Claude account: Claude lets only those
control your Mac. The owner's copy is [the Tact page on Claude](https://claude.ai/artifact/NNiGN5bLz1W1fAZfkgjJwH),
which opens only for people it has been shared with.

## Download

**[Latest release](https://github.com/7rido/tact/releases/latest)**:

- **Mac**: `Tact-…-mac.dmg`. Open it, drag Tact into Applications, then follow the steps below.
- **Windows** (tested on GitHub's Windows machines, not yet on a real PC): the `Tact-…-windows….zip`
  file, a first build for Windows 10/11. Its code is built and tested on GitHub's Windows machines,
  but it hasn't been tried on a real PC yet. Start with `look-only-check.ps1` from the zip, which only
  looks at the screen, and open an issue with its result.

The Mac app is signed with a home-made certificate, not by Apple, so the first start needs
**Open Anyway** (step 2 below). Each release lists SHA-256 checksums of its files.

## What you need

- A Mac with Apple silicon (M1 or later). Voice needs macOS 26.
- An API key for a model, Claude's or DeepSeek's (MiniMax and other OpenAI-style providers work
  too). Tact keeps the key in your Keychain and sends it only to that provider. Each use is billed
  to that account.

## The floating button

Tact lives in a small button in the corner of your screen. Its colour tells you what it is doing.

| | |
| --- | --- |
| <img src="app/images/1-waiting.png" height="56" alt="Blue dot"> | **Blue:** waiting for "Hey Tact". Nothing you say leaves your Mac. |
| <img src="app/images/2-listening.png" height="56" alt="Green dot with voice bars"> | **Green:** listening. The bars and the ring move with your voice. |
| <img src="app/images/3-working.png" height="56" alt="Orange dot with a progress arc"> | **Orange with an arc:** working. The arc fills as the steps run. |
| <img src="app/images/4-asking.png" height="56" alt="Button asking for an OK"> | **Asking first:** say "do it" or "cancel", or click. |
| <img src="app/images/5-done.png" height="56" alt="A check mark"> | **A check:** done, with the answer above it. |

Drag it anywhere: it snaps to the nearest side. Hover to see the last task, or a Stop button while
it works. Hold it to talk, double-click to do the last task again, and right-click for the model,
mute, remembered tasks, or hiding it in the menu bar.

## Set it up (about five minutes)

1. Get Tact.app: download the `.dmg` from the [latest release](https://github.com/7rido/tact/releases/latest)
   (or build it yourself, see [Build](#build-macos-apple-silicon-xcode) below). Open it and drag
   Tact into your Applications folder.
2. Open Tact. macOS says it can't check the developer: go to System Settings › Privacy & Security
   and choose **Open Anyway**, only if you trust who gave it to you.
3. In Tact's window type `add Claude key` (or `add DeepSeek key`) and paste your key into the box
   that opens. Claude keys come from the Claude Console at
   [platform.claude.com](https://platform.claude.com), which is separate from a claude.ai
   subscription.
4. Type `allow permissions` and allow Tact Helper in each question: Accessibility, Screen Recording
   and Input Monitoring. Then quit Tact and open it again.
5. Type `run self-test`. It checks everything in a few minutes, hands off.
6. Say "Hey Tact". The blue dot on the floating button turns green: you're on.

`dist-readme.txt` is the same guide in plain text, for the disk image.

## Things to say

- "Hey Tact, open Safari and look up the weather"
- "Make your text bigger"
- "Put the files on my desktop into a folder called Old"
- "Scroll down"
- "What do you remember?"
- "Show me how to make a new folder"
- "Learn my voice"
- "Mute" (or "put yourself on mute", "go quiet", "turn off your mic"): Tact stops listening until "Hey Tact"
- "Do it" / "Cancel"

Right after Tact replies you can carry on without "Hey Tact" for about 25 seconds ("and the other one", "do it
again"). When Tact needs your permission (sending, deleting, submitting), it asks out loud: say "do it" or
"cancel". Anything that costs money needs "yes, pay it". Escape in Tact's window, Escape twice anywhere, or "stop", stops anything.

<p align="center">
  <img src="app/images/ask.gif" width="379" alt="Tact asks before moving notes.txt to the Trash; the answer &quot;do it&quot; is said out loud, and it finishes.">
  <br><em>Asking first, answered by voice.</em>
</p>

<p align="center">
  <img src="app/images/window.png" width="460" alt="Tact's window: a line to type a task, Talk and Stop buttons, what it heard and did, and the list of things you can say.">
  <br><em>Tact's window: type or talk, see what it did, and open "What can I say?" for everything it understands.</em>
</p>

## Let Claude walk you through it

Paste this into a chat with Claude, and it will take you through the setup step by step. (It
starts from the `.dmg` in the [latest release](https://github.com/7rido/tact/releases/latest).)

```text
I want to set up Tact, a voice assistant that works my Mac for me (it clicks, types and opens apps after I say "Hey Tact"). I have downloaded Tact.dmg. Walk me through it one step at a time and wait for me after each step:
1. Opening the disk image and dragging Tact to my Applications folder.
2. Opening Tact the first time: macOS says it can't check the developer, so I need System Settings > Privacy & Security > Open Anyway.
3. Getting an API key: for Claude from the Claude Console (platform.claude.com, which is separate from a claude.ai subscription), or for DeepSeek from platform.deepseek.com. Explain that each use is billed to that account.
4. Typing "add Claude key" (or "add DeepSeek key") in Tact and pasting the key into the box it opens.
5. Typing "allow permissions" and allowing Tact Helper under Accessibility, Screen Recording and Input Monitoring, then quitting and reopening Tact.
6. Typing "run self-test" to check everything works, then trying "Hey Tact, open Safari".
Never ask me to paste my key into this chat.
```

## What it does and doesn't do

- It asks before anything that sends, submits, deletes or pays. It won't type into password
  fields (the helper refuses) and can't read what is in them, and it is told never to enter card
  numbers.
- Until you say "Hey Tact", what the microphone hears stays on your Mac.
- What it sees on screen, and what you ask, go to the model whose key you added, so it can plan.
- Your settings, notes and remembered tasks stay on your Mac, in the `.antdrive` folder in your
  home folder.

## How it is put together

| Folder | What it is |
| --- | --- |
| `app/index.html` | The page: UI, agent loop, voice commands, memory of tasks, schedules. Runs as a Claude artifact (installed as a desktop app) or inside Tact.app. |
| `antdrive-helper-swift/` | The Swift helper, Tact's eyes and hands: screen capture, accessibility, input, speech, the floating button, files, model calls with your own key. JSON lines on stdin/stdout. Also `Sources/TactApp`, the standalone Tact.app shell (WKWebView). |
| `planner/` | Notes the planner reads before every plan (general tips and per-app tips). |
| `tests/` | Smoke tests against stand-ins (`tests/run_smoke.sh` runs every scenario), unit tests (`tests/*_test.mjs`), helper probes, and live test scripts. They run on a Mac before a change is merged: GitHub's cloud builds and tests only the Windows version, and the Mac download for a release is made on a Mac with `antdrive-helper-swift/release-mac.sh`. |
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
