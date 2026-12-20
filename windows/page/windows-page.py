"""Makes the Windows bundle's copy of the page know it is on Windows (build.sh runs this on the copy;
the repository's own page is never touched). Every change does nothing unless the helper's hello says
os "windows", so the same patch could land in app/index.html unchanged. Each anchor must be found
exactly once, or the build stops: then the Mac page moved and this file needs a look.

  python3 page/windows-page.py dist/Tact-Windows/page/index.html
"""
import sys

WIN_RULE = r'''
const WIN_RULE = () => ON_WINDOWS ? `THIS COMPUTER IS A WINDOWS PC, not a Mac. Where the rules above give Mac-only knowledge
(Finder, Spotlight, System Settings, the Dock, the menu bar, Launchpad), use the Windows way instead:
- Shortcuts: write them with cmd as above (cmd+c, cmd+l, cmd+shift+t, cmd+Return); cmd is pressed as Ctrl
  on this PC. Never write ctrl+Return, ctrl+Backspace, alt+s, alt+F4 or shift+Delete: they are refused.
  The Windows key: win+d shows the desktop, win+e opens File Explorer.
- Apps: open_app with the app's name ("Notepad", "Microsoft Edge", "File Explorer", "Settings",
  "Calculator"); "Safari" or "the browser" means Microsoft Edge. Never use the Start menu by clicking.
- Files in File Explorer, by keyboard: go to a folder: open_app "File Explorer", key cmd+l, type the
  path (%USERPROFILE%\\Documents\\Sub), key Return; the window title is then the folder's name.
  Select an item: type its name right after the folder opens. New folder: cmd+shift+n, type the name,
  Return. Rename: select, F2, type the new name, Return. Copy: cmd+c, go to the folder, cmd+v.
  Duplicate: cmd+c then cmd+v in the same folder (never cmd+d: on Windows it deletes).
  Move: cmd+x, go to the folder, cmd+v. To the Recycle Bin: select, cmd+backspace (risk delete; it
  is pressed as Delete). Open: select, Return.
- Settings: open_app "Settings". Downloads, Documents, Desktop and Pictures are in %USERPROFILE%.
- Say "Recycle Bin" (not Trash), "File Explorer" (not Finder) and "Settings" (not System Settings).` : "";
'''

EDITS = [
    # 1. Know the system from the helper's hello (the Mac helper sends no "os": nothing changes there).
    ('ui.note(`helper ${hello.impl} v${hello.version}, permissions ${JSON.stringify(hello.permissions)}`);',
     'ui.note(`helper ${hello.impl} v${hello.version}, permissions ${JSON.stringify(hello.permissions)}`);\n'
     'const ON_WINDOWS = hello.os === "windows";\n'
     '// The app\'s own sentences in Windows terms (only on Windows). Never used on text that holds data\n'
     '// (file names, what the model said, what was read): those stay as they are.\n'
     'const winWords = (s) => !ON_WINDOWS || s == null ? s : String(s).replace(/\\bthe Trash\\b/g, "the Recycle Bin").replace(/\\bTrash\\b/g, "Recycle Bin")\n'
     '  .replace(/\\bFinder\\b/g, "File Explorer").replace(/\\bthe menu bar\\b/g, "the notification area").replace(/\\bSystem Settings\\b/g, "Settings")\n'
     '  .replace(/\\byour Keychain\\b/g, "Windows Credential Manager");\n'
     'const TRASH = () => ON_WINDOWS ? "the Recycle Bin" : "the Trash";'),
    # Keys are kept in Windows Credential Manager, not a Keychain: the first-run line and the help say so.
    ("const NEEDS_KEY = 'To start, give Tact a model to think with: type \"add Claude key\" (or \"add DeepSeek key\") and paste your API key into the box. It is kept in your Keychain.';",
     "const NEEDS_KEY = winWords('To start, give Tact a model to think with: type \"add Claude key\" (or \"add DeepSeek key\") and paste your API key into the box. It is kept in your Keychain.');\n"
     'if (ON_WINDOWS) for (const w = document.createTreeWalker($("help"), NodeFilter.SHOW_TEXT); w.nextNode();) w.currentNode.nodeValue = winWords(w.currentNode.nodeValue);\n'
     'if (ON_WINDOWS) $("aikey").title = "Opens a secure Windows box for the key: it goes into Windows Credential Manager and never into this window";'),
    # The messages after saving or removing a key name the same store.
    ('const keyStore = () => "your Keychain";',
     'const keyStore = () => winWords("your Keychain");'),
    # 2. The planner is told it is on Windows.
    ('// Always added, whatever the planner files say: changing these needs an app update (and the',
     WIN_RULE.strip() + '\n// Always added, whatever the planner files say: changing these needs an app update (and the'),
    ('  if (!base) return [SYSTEM_PROMPT, LATE_RULE(), LIVE_RULE(), mine, bg, SPEED_RULE(), priv].filter(Boolean).join("\\n\\n");',
     '  if (!base) return [SYSTEM_PROMPT, WIN_RULE(), LATE_RULE(), LIVE_RULE(), mine, bg, SPEED_RULE(), priv].filter(Boolean).join("\\n\\n");'),
    ('  return [base.trim(), LATE_RULE(), LIVE_RULE(),',
     '  return [base.trim(), WIN_RULE(), LATE_RULE(), LIVE_RULE(),'),
    # 3. A switch the helper says it can't do (out of sight on Windows) says so instead of failing mid-task.
    ('const OUT_OF_SIGHT = () => prefs.outOfSight === true;',
     'const OUT_OF_SIGHT = () => prefs.outOfSight === true && !(hello.missing ?? []).includes("out_of_sight");'),
    ('  if (key === "files" && on && !HELPER_14) return "File access needs the newer helper (0.14).";',
     '  if (key === "files" && on && !HELPER_14) return "File access needs the newer helper (0.14).";\n'
     '  if (key === "outOfSight" && on && (hello.missing ?? []).includes("out_of_sight")) return ON_WINDOWS\n'
     '    ? "Out of sight isn\'t available on Windows: many Windows apps ignore clicks and keys sent to a covered window, so I work in the window in front."\n'
     '    : "Out of sight needs the newer helper.";'),
    # A helper without short video clips (Windows): a model that takes video gets the pictures instead.
    ('const extVideo = () => { const c = HELPER_13 ? extChoice() : null;',
     'const extVideo = () => { const c = HELPER_13 && !(hello.missing ?? []).includes("clip") ? extChoice() : null;'),
    # 4. What it says and asks, in Windows words.
    # (the model's own answers are left alone: WIN_RULE asks it for Windows words)
    ('      if (op === "trash") risk = `move ${list} to the Trash`;',
     '      if (op === "trash") risk = `move ${list} to ${TRASH()}`;'),
    ('      else if (o.would === "replace") risk = `replace the file "${base(o.path)}" (the old one goes to the Trash)`;',
     '      else if (o.would === "replace") risk = `replace the file "${base(o.path)}" (the old one goes to ${TRASH()})`;'),
    # Ctrl+D deletes in File Explorer and Outlook: on Windows cmd+d (pressed as Ctrl+D) asks first.
    ('const RISKY_KEYS = /^(cmd\\+(enter|return|backspace|delete)|',
     'const RISKY_KEYS = ON_WINDOWS ? /^(cmd\\+d|cmd\\+(enter|return|backspace|delete)|cmd\\+shift\\+(delete|d|enter|return)|shift\\+cmd\\+(delete|d|enter|return)|cmd\\+(option|alt)\\+backspace)$/i : /^(cmd\\+(enter|return|backspace|delete)|'),
    # show me once: the bubble names a shortcut the way it was pressed
    ('  if (s.kind === "key") return `press ${s.text}`;',
     '  if (s.kind === "key") return `press ${ON_WINDOWS ? String(s.text).replace(/\\bcmd\\b/g, "ctrl") : s.text}`;'),
    ('ui.status("The button is hidden: it comes back while I work or ask. Bring it back from the Tact item in the menu bar.");',
     'ui.status(winWords("The button is hidden: it comes back while I work or ask. Bring it back from the Tact item in the menu bar."));'),
]

def main(path):
    s = open(path, encoding="utf-8").read()
    for old, new in EDITS:
        n = s.count(old)
        if n != 1:
            sys.exit(f"windows-page.py: expected this once in the page, found it {n} times:\n  {old[:110]}")
        s = s.replace(old, new)
    open(path, "w", encoding="utf-8").write(s)
    print(f"windows-page.py: {len(EDITS)} changes")

if __name__ == "__main__":
    main(sys.argv[1])
