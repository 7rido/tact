# Tact for Windows

Same page (`app/index.html` at the top of this repository, unchanged), new eyes and hands.

| Part | What it is | Mac counterpart |
| --- | --- | --- |
| `helper/` -> `antdrive-helper.exe` | Rust. Same JSON lines on stdin/stdout as the Mac helper. | `antdrive-helper-swift/Sources/AntdriveHelper` |
| `shell/` -> `Tact.exe` | Rust, WebView2 (wry/tao). Serves the page the `desktop` API (`shell/src/shim.js`, made from the Mac shim). | `Sources/TactApp` |
| `shell/src/pill.html`, `pill.rs` | The floating button, drawn by Tact.exe in its own transparent always-on-top window; answers the page's `pill`/`pill_level` commands before they reach the helper, adds its sizes to `settings` answers, sends `pill_click`/`pill_menu`/`pill_hover`/`pill_moved` in the helper's output. | `AntdriveHelper/Pill.swift` |
| `shell/src/overlay.html`, `overlay.rs` | Marks on the screen: the ring on a target (`highlight`), guide marks and captions (`draw`, `draw_clear`), ripples where Tact clicks and the pointer's tail. Tact.exe answers these commands itself (as the Mac helper does), one click-through window per screen, shown only while something is drawn. The helper reports clicks and glide points as `fx` events, which Tact.exe takes out of what the page sees. | `AntdriveHelper/Highlight.swift`, `Draw.swift` |
| `shell/src/tray.rs` | Notification-area icon with the page's menu + Quit Tact; closing the window hides it (as Tact.app) | TactApp `setStatusItem` |
| `build.sh` | Cross-compiles on the Mac (mingw-w64) and assembles `dist/Tact-Windows/` + `.zip`. The page comes read-only from the repository's last commit. | `build-app.sh`, `make-dmg.sh` |

## What the Windows helper does

| Command / action | Windows API | State |
| --- | --- | --- |
| observe: picture | GDI BitBlt of the monitor holding the front window, JPEG | built, untested |
| observe: elements | UI Automation (control view walk, 600 ms / 4000-node budget), Mac role names; never a password field's value | built, untested |
| clicks, drag, scroll, mouse_move | SendInput (absolute 0..65535 over the virtual desktop), Per-Monitor-V2 DPI aware | built, untested |
| type, key, hold_key | SendInput (Unicode for text; VK codes for keys); `cmd` = Ctrl | built, untested |
| set_value | click, Ctrl+A, type (refused on password fields) | built, untested |
| open_app / open_url | ShellExecute, Mac app names mapped (Safari -> Edge, Finder -> File Explorer...); only http(s) URLs; never cmd/powershell/scripts | built, untested |
| guard + Esc twice | low-level keyboard and mouse hooks, own input tagged in dwExtraInfo | built, untested |
| speak | SAPI 5 default voice (Tact.exe also speaks the page's `say`) | built, untested |
| stt (voice input) | Windows.Media.SpeechRecognition continuous dictation. Needs "Online speech recognition" ON (audio goes to Microsoft, unlike the Mac). | built, untested |
| stt_level (mic level) | IAudioMeterInformation peak on the communications microphone, x1.33 (about the Mac's RMS x4), 10 a second while listening | built, untested |
| keys | Credential Manager (generic, `dev.antdrive.keys/<provider>@<host>`), Windows credentials box for pasting | built, untested |
| llm, key_check | ureq + rustls, same rules as Llm.swift (key only to its host, https only, no redirects) | runs on the Mac against a stand-in |
| zoom | GDI crop | built, untested |
| own window | when Tact.exe is in front, the next real window in Z-order is looked at and refocused before keys/typing (Tact.exe grants AllowSetForegroundWindow; helper falls back to a tagged Alt tap) | built, untested |
| session_state, a11y_state | input desktop check; SystemParametersInfo | built, untested |
| observe `ocr: true` -> `seen` (s1, s2 ... with frames; the page clicks and checks them) | Windows.Media.Ocr on the front window's full-size pixels (GDI), own thread; lines ordered as Ocr.swift (rows of 1/60, left to right, 140 at most) in `helper/src/seen.rs` | ordering tested on the Mac; recognition untested |
| watch, region_sig, observe film/changed_region (live view) | `helper/src/live.rs` (the Mac Capture.swift numbers: 40x25 tiles, change >10, busy tiles stop counting, 3+ tiles = movement, settled after 150 ms, film every 0.18 s, 30 kept at 640 px, 12x12 region signature) fed by `win/stream.rs` (~10 frames/s, StretchBlt to max_side, private mode black-out); act waits for the screen to settle instead of a fixed pause | logic unit-tested on the Mac; the capture loop untested on Windows. No `clip` (video): the page uses the filmstrip pictures instead |
| record (show me once) | `helper/src/recorder.rs` (the Mac Recorder.swift rules: typing runs end after 1.2 s, Backspace takes a letter back, shortcuts and named keys as `key` steps, scrolls added up and sent after 0.6 s, a password field (clicked, or focused when a run starts) hides everything until the next click, Tact's own windows skipped, private-mode apps noted as hidden, ten minutes at most then `demo_timeout`) fed by `win/record.rs` from the guard's low-level hooks (Tact's own input skipped by its mark), clicks named with UI Automation (nearest named control, Mac role names, `rel` in its window), click counts from the double-click time and box, characters from the front app's keyboard layout | logic unit-tested and run over the protocol with the stand-in's test feed (`debug_demo_input`); hooks and UI Automation lookups untested on Windows. Windows limits: nothing in an administrator window is seen; a letter typed through a dead key (´ then e) comes out plain; Ctrl shortcuts are written as the Mac's `cmd+…` (pressed as Ctrl) and Delete in File Explorer as `cmd+BackSpace`, so the page's ask-first rules see them on replay (unit test: every recorded shortcut passes the key gate); the password check counts a failed lookup as a password field; `record` errors when the hooks aren't in |
| privacy (private mode) | `helper/src/privacy.rs` + win/mod.rs: picked apps by program file (notepad.exe, as observe reports it); pictures, zoom and word reading black out every window of other apps (painted in stacking order, so covered parts are black too); another app in front is a placeholder with no elements, text or words; no input unless the app in front is picked, and (beyond the Mac) unless the window under a click, drag or scroll point is; open_app only for picked apps; files off | rules tested on the Mac (unit + protocol); the black-out and the window checks untested on Windows. Open risk until a PC run: whether the window walk (FindWindowExW from the top) includes the shell's own popups (notifications, Start). If it doesn't, a notification over a shared app would show; `look-only-check.ps1` lists every window walked to settle it. Store apps count by their own program (CalculatorApp.exe), not ApplicationFrameHost.exe. Windows are listed right before and after each picture and both lists black out; a stream frame taken while the picked apps changed is dropped. Also to check on a PC: a full-screen click-through window of another program (a game or GPU overlay) would black out the whole picture; the window list shows each window's style |
| files (list, find, read, info, write, mkdir, move, copy, trash, open, reveal; `dry`) | `helper/src/files.rs`, plain Rust file calls; Recycle Bin by SHFileOperation (FOF_ALLOWUNDO + FOF_WANTNUKEWARNING, no auto-yes, fixed drives only); open by ShellExecute (documents, pictures, sound, video, folders only); reveal by SHOpenFolderAndSelectItems; PDF via pdf-extract in a second run of the helper (`--pdf-text`: the library prints on stdout; 8 s limit, 40 pages), Word/OpenDocument via their zipped XML, RTF parsed | rules and reading tested on the Mac; Windows calls untested |

## Refused on purpose (fail closed, never a quiet "ok")

out of sight (`target_pid`),
the MCP server, `fill`/`select`/`stroke`. Also refused: Shift+Delete
(permanent delete), send/delete shortcuts written with `ctrl` (the page's ask-first rules only know
the Mac's `cmd` form; written as `cmd` they are asked about, then pressed as Ctrl), Alt+S, Alt+F4,
most Win+ keys, Delete in File Explorer (cmd+backspace, which the page asks about, becomes Delete there), multi-key strings, apps not in the Start menu / App Paths / the Mac-name table, acting on an administrator window or while the PC is locked.

Not built yet (answer harmlessly): live change stream (`watch`), film/clip, voice choice. Started by Tact.exe (TACT_DRAWS_PILL=1) the helper reports `1.7.0-windows`: model
calls on, the floating button on (Tact.exe draws it), helper speech off (Tact.exe speaks the page's
`say`). Started any other way it reports `1.6.0-windows`, so the page doesn't put its questions on a
button nobody draws (see helper/src/main.rs).

## The floating button

Ported from Pill.swift: sizes (pill/text/orb scale), colors per state, breathing, shimmer, voice
ring, progress arc, done check + pop, wake pop, fail shake, waveform, label (live speech keeps its
end), buttons (last one primary), bubble (6 lines, timed), dwell-to-click, high contrast, reduce
motion, gestures (click waits 350 ms for a double; long press 0.5 s = talk; drag then snap to the
nearer side; right-click menu), position saved in `~/.antdrive/pill.json`. Windows-specific: the glass
is a tinted glass (no blur behind a shaped window); the margin around the glass lets clicks through
(WS_EX_TRANSPARENT toggled by watching the pointer, own flags kept); the window never takes focus,
isn't in Alt+Tab, and is left out of screen captures (WDA_EXCLUDEFROMCAPTURE), Tact's own included.
Double-click uses Windows' double-click time.

## Marks on the screen

Ported from Highlight.swift and Draw.swift: color (setting `overlay_color`, default #f2a33a), text
size (`overlay_text_size`, 11-40), high contrast (thicker lines, dark outline), reduce motion (no
grow-in, no pointer tail), click effects on/off (`click_effects`, on by default). Ring: grows in from
10 px larger over 180 ms, fades over the last 300 ms, 700 ms default (100-10000). Ripple 400 ms, tail
dots 350 ms (at most 40). Marks: circle, box, underline (drawn left to right), arrow (from 90 left /
70 up unless `from` is given, head once drawn), number (a dot with the step), text; each can carry a
text bubble (below the target, above when no room, at an arrow's tail; 340 px wide at most). They
appear over 260 ms and fade over the last 400 ms; `ms` 0 keeps them until cleared. Positions are the
helper's (physical screen pixels); Tact.exe turns them into each screen's own units. The windows are
click-through, never take focus and are left out of screen captures (ANTDRIVE_HL_CAPTURABLE=1 lets a
test capture them, as on the Mac).

## File access

Ported from Files.swift with the same ops, answers (paths written `~/Documents/x.txt`, forward
slashes, so the page's questions name files right) and limits: only the user's folder (links and
junctions followed first); never AppData, dot folders or dot files, and hidden/system items aren't
listed or found; secret-looking names never read, written, copied or moved; nothing deleted (the
Recycle Bin, and a replaced file goes there first; drives without a Recycle Bin are refused; if
Windows can't recycle something (too big for the Bin) it is designed to show Windows' own question
instead of deleting it, which has NOT been seen on a PC yet); move and copy never
overwrite; the home folder's own folders (Desktop, Documents, Downloads, Pictures, Music, Videos,
OneDrive ...) are never moved or binned; no file is made with a name Windows or macOS would run
(.exe, .bat, .ps1, .lnk, .url ... and the Mac's list); names Windows treats specially (CON, NUL, a
trailing dot or space, a ":" stream) are refused; "open" only documents, pictures, sound, video and
folders. The user's folders are taken from where Windows keeps them (SHGetKnownFolderPath), so with
OneDrive backup "~/Documents" means OneDrive's Documents, and "~/Movies" means Videos; those and the
OneDrive folders are own folders too. Hidden or system items (desktop.ini, NTUSER.DAT) are refused by
exact path as well, and a search by words never downloads a OneDrive file that's only online. A path
whose links Windows can't follow is refused. Windows-specific: "access denied" is explained as Controlled folder access (ransomware
protection) or a file open elsewhere. Differences from the Mac: search walks the folder itself (by
name, and by words inside text, Word, RTF and PDF files under 5 MB, 6 s at most) instead of asking
Spotlight, so it is slower on big folders; old Word .doc files can't be read (the Mac can); folders
redirected outside C:\Users\<name> (e.g. Documents moved to D:) are outside the limit.

## What has and hasn't run

- Ran on the Mac: unit tests (keys/safety, URL and app rules, endpoints); `tests/protocol_smoke.py`
  against the stand-in backend; `tests/run_shell_mac.py`: the real page inside the shell (Mac build),
  hidden, with the stand-in helper and a stand-in Claude API: start-up, a no-model task, two planned
  tasks, file access refused, and a "Send" click asked about first (test answered Cancel).
- Button: `tests/pill_compare.py` draws all five states in Chrome on the Mac next to the Mac's own
  pictures (app/images); `tests/pill_gestures.py` drives it with a real mouse in Chromium (click,
  double, slow clicks, long press, right-click, drag, a button, dwell); `run_shell_mac.py` also sends a
  menu pick and a double-click through Tact.exe to the page. Not run: the Windows window layer
  (transparency, click-through, focus, drag/snap on a real screen, menus, the icon), Segoe UI.
- Marks: `tests/overlay_compare.py` draws every mark shape with the Windows code in Chrome next to
  the Mac helper's own drawing of the same scene (a private build of the Mac helper, run with
  ANTDRIVE_DRAW_SNAPSHOT in a scratch folder): default look, and a second scene with a wrapped
  160-character caption, high contrast, another color, text size 24, a bubble flipped above a target
  at the bottom edge and an arrow from a given point (docs/marks-mac-vs-windows.png). Drawn with the
  Mac's font, not Segoe UI. The ring, ripple and pointer tail were checked against Highlight.swift's
  numbers only (the Mac has no picture of them). `run_shell_mac.py` checks that live captions and guide
  marks reach Tact.exe's marks window (which loads, draws and goes idle with no script errors), and
  that a click task's ripple goes to it. Not run: the Windows windows themselves (click-through,
  capture exclusion, several screens, scaling above 100%).
- Files: unit tests run every limit (outside, up and out, a link leading out, AppData, dot folders,
  own folders, .bat/.lnk, trailing dot, ":" stream, device names, secret names, unknown op) and a whole
  job (write, refuse overwrite, replace via the bin, read, mkdir, move into a folder, copy, refuse copy
  over, list without AppData/dot folders, find by words, trash dry and real, open a folder, refuse a
  script); reading Word (.docx), PDF, RTF, UTF-16 and broken files. `tests/run_files_mac.py` runs the
  real page in Tact.exe with file access on: writes a file, reads it back, and asks before the Trash
  (answered Cancel, the file stays). `protocol_smoke.py` checks the limits and a dry run, also on a PC
  in its look-only run (nothing is changed). Not run: the Recycle Bin, open and reveal on Windows,
  Controlled folder access, OneDrive folders, and the path rules on real Windows paths (drive letters,
  backslashes, case) have NOT run anywhere: the Mac tests use Mac paths, and no Wine was used.
  `tests/pdf_stdout_check.py` reads awkward PDFs (a font that makes the library print, a broken table,
  300 pages, garbage, a cut-off file) through the built helper and checks every output line is JSON.
- Private mode: unit tests (who is shared; covered parts black) and `protocol_smoke.py` against the
  stand-in (placeholder app, no keys, no files, no unshared app opened, a picked app seen and clicked,
  off again). `look-only-check.ps1` saves a private-mode picture with only Notepad shared, to look at.
- Reading words: `seen.rs` unit test (row order, ids, frames in screen pixels, 140 at most);
  `protocol_smoke.py` checks the shape (on a PC, real words); `look-only-check.ps1` lists the first
  lines it reads. Not run: Windows' recognition itself. Differences from the Mac: no "fast" level
  (Windows has one), no confidence filter (Windows gives none), and it needs one of the user's
  Windows languages to have text recognition (most do; Settings, Time & language, Language).
- Compiled and linked for Windows x64 (real PE files, only Windows system DLLs + WebView2Loader.dll).
- First PC check, no Python needed: `powershell -ExecutionPolicy Bypass -File .\look-only-check.ps1` (in the zip).
- NOT run anywhere yet: every Windows API call above. First run on a PC should look only:
  `python tests/protocol_smoke.py helper\antdrive-helper.exe` (hello, observe, refusals; sends no input).

## Tact.exe extras

- `notification.show` ("Tact is waiting for your OK: …" when it asks while hidden): a Windows
  notification from the notification-area icon (a balloon; Windows 10/11 show it as a notification);
  with no icon, the taskbar button flashes. `menu.popup` (the page's own right-click menu): a native
  menu, picks run the page's callback. Both followed end to end on the Mac (`run_shell_mac.py`, test
  hooks in the Mac build only); the Windows calls themselves untested.
- Short video clips (`clip`, for a user's own model that takes video): not built; the page patch
  then sends that model the recent pictures instead.
- Out of sight: refused (many Windows apps ignore input sent to a covered window, so it can't be made
  reliable without a PC); the page's Labs switch says so (`windows-page.py`).

## The page on Windows

`page/windows-page.py` changes the bundle's own copy of the page at build time (the repository's page
is never touched); each change is anchored and the build stops if an anchor moves. Everything it adds
is off unless the helper's hello says `os: "windows"`, so it could land in app/index.html as it is:
the planner gets a Windows section (cmd is pressed as Ctrl, File Explorer by keyboard, Settings, Edge
for Safari, which shortcuts are refused), and what Tact says and asks uses Windows words (Recycle
Bin, File Explorer, the notification area, Settings). Checked end to end on the Mac
(`run_shell_mac.py`: every planning call carries it; a spoken "Trash" comes out "Recycle Bin").
Only Tact's own sentences change (the Recycle Bin questions, the hide message); file names and
the model's own words are never rewritten (the planner is asked for Windows words instead). Cmd+D
asks first on Windows (pressed as Ctrl+D, which deletes in File Explorer and Outlook); the planner
duplicates with copy and paste. `tests/page_patch_check.py` runs these rules in node for Windows and
the Mac (unchanged there). The Mac's setup page (Apple silicon, Open Anyway) only shows when the
page is opened without Tact around it, never inside Tact.exe.
Show-me-once replay is not checked end to end: the steps it records and the app names it reports
are (an app's reported name leads back to the same app through open_app: unit test).

## Page changes still worth making (in app/index.html itself, together with the Mac side)

0. The button's "Hide to the notification area" message says "the menu bar"; file questions and
   rules say "the Trash" and "Finder" (on Windows: the Recycle Bin, File Explorer).
1. Read `hello.os` / `hello.missing` instead of version numbers; then the helper can report its real version.
2. Tell the planner it is on Windows (Ctrl not Cmd, File Explorer, Edge, Recycle Bin) when `hello.os == "windows"`.
3. Add Windows send/delete shortcuts to RISKY_KEYS (ctrl+enter, alt+s, shift+delete) so the helper's refusals become asks.
4. `HELPER_REL` + `.exe`, logs under `%LOCALAPPDATA%` instead of `~/Library/Logs`, no `/usr/bin/*` spawns.
   (Running inside the Claude desktop app on Windows likely needs 4; Tact.exe doesn't.)
