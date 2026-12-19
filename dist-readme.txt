TACT
Talk, and it acts: a voice and text assistant that works your Mac for you.

You say or type what you want ("open Wikipedia and look up Apple silicon",
"put these files in a folder called Taxes"), and Tact looks at the screen,
clicks, types and opens things, the way you would. It asks you first before
anything that sends, submits, pays or deletes.

WHAT YOU NEED
- A Mac with Apple silicon (M1 or later).
- macOS 26 is what it has been used on. It is built to start on macOS 14
  and later, but that has not been tried, and talking to it by voice
  needs macOS 26.
- An API key for a model, because Tact needs one to think with:
    Claude:   make a key in the Claude Console, platform.claude.com
              (how: platform.claude.com/docs/en/get-api-key).
              This is separate from a claude.ai subscription.
    DeepSeek: make a key at platform.deepseek.com/api_keys.
  Each use is billed to that account by the provider, a little per task.

SET UP (about five minutes)

1. Drag "Tact" onto "Applications" in this window.

2. Open Tact from your Applications folder.
   macOS will warn that it can't check who made it. That is expected: it
   was signed by the person who gave it to you, not through Apple.
   Open System Settings, Privacy & Security, scroll down, and choose
   "Open Anyway" next to Tact. Only do this if you trust who gave you
   this file.

3. In Tact's window, type:  add Claude key   (or: add DeepSeek key)
   A box appears. Paste your key there. It is kept in your Mac's Keychain
   and is only ever sent to that provider.

4. In Tact's window, type:  allow permissions
   macOS then asks whether "Tact Helper" may use Accessibility, Screen
   Recording and Input Monitoring. Tact needs them to see the screen, to
   click and type, and to notice when you take over. Allow each one, in
   the question or in System Settings, Privacy & Security. Then quit Tact
   (from its "Tact" item in the menu bar) and open it again.
   The first time you press Talk, macOS also asks for the Microphone.

5. Type a task, or press Talk and say one. To check that everything
   works, type:  run self-test   (about four minutes, hands off).

GOOD TO KNOW
- Escape in Tact's window, or Escape twice anywhere, stops whatever
  it is doing. Moving the mouse yourself stops it too.
- Closing the window doesn't quit Tact: it stays as a small floating
  button and a "Tact" item in the menu bar. Quit it from there.
- What Tact sees on your screen, and what you ask, go to the provider
  whose key you pasted, so it can plan. Nothing goes to the person who
  gave you this.
- Working on your files directly is off to begin with. If you say
  "file access on", Tact can find, read, create, move and rename files in
  your home folder by itself (never in Library or hidden folders, and it
  asks before the Trash or replacing a file). What it reads then goes to
  your provider too. "File access off" turns it off.
- Private mode, in its settings, hides the apps you choose from it.
- With a provider other than Claude, Tact asks before every Return and
  Delete, because it doesn't take that model's word on what is risky.
- Your settings and what it learns stay on your Mac, in the folder
  .antdrive in your home folder. Its log is in Library/Logs/Antdrive.
- It doesn't update itself. A newer version is a newer copy of this file.
- To remove it: quit Tact, delete it from Applications, and delete the
  .antdrive folder. Your key can be removed first with "remove Claude key".

This is a personal project, shared as it is. It has only ever run on one
Mac, and with a stand-in for the provider, not yet with a real key. Tell
the person who gave it to you how it went.
