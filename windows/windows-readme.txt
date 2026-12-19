Tact for Windows (first test build)
===================================

Tact is a voice assistant that can use your PC: it looks at the screen, clicks and types for you,
and asks before anything that sends, deletes or pays. Press Esc twice to stop it at any moment.

Start: unzip this folder anywhere, then double-click Tact.exe.
  - Windows may say "Windows protected your PC" (the app isn't signed yet): More info > Run anyway.
  - Tact.exe needs WebView2, which Windows 11 has, and Windows 10 gets with Microsoft Edge.
  - In Tact's window type "add Claude key" (or "add DeepSeek key") and paste your API key as the
    password in the Windows box. It is kept in Windows Credential Manager and only sent to that provider.

Voice: Windows' speech recognition needs "Online speech recognition" on
(Settings > Privacy & security > Speech) and the microphone allowed for desktop apps
(Settings > Privacy & security > Microphone). Typing works without either.

The floating button sits in the bottom-right corner, as on the Mac: click to talk or stop, hold to
talk, double-click to repeat the last task, drag it to either side, right-click for the menu. Closing
Tact's window keeps Tact running from the button and its icon next to the clock; Quit is in both menus.

While it works, Tact rings what it's about to click and shows a ripple where it clicks; in Guide mode
it circles, boxes and points at things with short notes, as on the Mac. Color and text size are in
Tact's settings. These marks are left out of screenshots, so Tact never sees its own drawings.

File access works as on the Mac once it's switched on (say "file access on"): only your own folder,
never AppData or hidden files, nothing is overwritten, and nothing is deleted: it goes to the
Recycle Bin, after Tact asks you. If something is too big for the Recycle Bin, Windows should ask you
itself before deleting it (not yet seen on a real PC: try it first with a file you don't need). If Windows Security's ransomware protection blocks a change, allow
Tact there (Virus & threat protection, Ransomware protection, Controlled folder access).

Reading words off the screen (for apps and games with no labels) uses Windows' own text recognition,
on this PC, in your Windows languages.

Private mode works as on the Mac: pick the apps Tact may see (Privacy and your notes); everything
else is blacked out in what it sees, and it won't click or type outside those apps.

Live view works as on the Mac: Tact notices when the screen changes and settles, and can look at
the last few seconds as pictures (the Mac's short video clip isn't built; pictures are used).

Show me once works as on the Mac: say "watch me", do the task, say "done". Password fields,
Tact's own window and apps hidden by private mode are never written down.

Not in this build yet: working out of sight. Tact says so if you ask for it.
Windows running as administrator (and Windows' own security prompts) can't be controlled by Tact.
