"""Checks the Windows page patch's rules in isolation (node): the patched lines are cut from a
patched copy of the Mac page and run with ON_WINDOWS true and false.
  python3 tests/page_patch_check.py [mac repo]"""
import os, re, subprocess, sys, tempfile
REPO = sys.argv[1] if len(sys.argv) > 1 else subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, cwd=os.path.dirname(os.path.abspath(__file__))).stdout.strip()
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
d = tempfile.mkdtemp(prefix="tact-page-")
subprocess.run(f'git -C "{REPO}" archive HEAD app/index.html | tar -x -C "{d}"', shell=True, check=True)
page = d + "/app/index.html"
subprocess.run([sys.executable, ROOT + "/page/windows-page.py", page], check=True)
s = open(page, encoding="utf-8").read()
def line(start):
    m = [l for l in s.split("\n") if l.startswith(start)]
    assert len(m) == 1, start; return m[0]
i = s.index("const winWords"); winwords = s[i:s.index(";\n", s.index("const TRASH")) + 2]
js = "\n".join([winwords, line("const RISKY_KEYS ="), line("const keyStore ="), r'''
const out = [];
const t = (name, ok) => { out.push((ok ? "ok   " : "FAIL ") + name); if (!ok) process.exitCode = 1; };
t("Windows: cmd+d (pressed as Ctrl+D, which deletes in File Explorer and Outlook) asks first", RISKY_KEYS.test("cmd+d"));
t("Windows: the Mac's own risky keys still ask", ["cmd+return", "cmd+backspace", "cmd+shift+d", "cmd+alt+backspace"].every((k) => RISKY_KEYS.test(k)));
t("Windows: plain keys don't", !["cmd+c", "cmd+v", "cmd+s", "Return", "cmd+shift+t"].some((k) => RISKY_KEYS.test(k)));
t("Windows: the app's sentences say Recycle Bin and File Explorer", winWords("Bring it back from the Tact item in the menu bar.") === "Bring it back from the Tact item in the notification area." && TRASH() === "the Recycle Bin");
t("Windows: keys are said to be kept in Windows Credential Manager, not the Keychain", winWords("It is kept in your Keychain.") === "It is kept in Windows Credential Manager.");
t("Windows: saving or removing a key names Windows Credential Manager", `Saved in ${keyStore()}.` === "Saved in Windows Credential Manager." && `Removed the Example key from ${keyStore()}.` === "Removed the Example key from Windows Credential Manager.");
t("a missing sentence stays missing (no \"undefined\")", winWords(null) === null && winWords(undefined) === undefined);
console.log(out.join("\n"));'''])
mac = js.replace("const winWords", "const ON_WINDOWS = false;\nconst winWords", 1)
win = js.replace("const winWords", "const ON_WINDOWS = true;\nconst winWords", 1)
macjs = r'''
const m = [];
if (RISKY_KEYS.test("cmd+d")) { console.log("FAIL Mac: cmd+d must not ask (Finder's Duplicate)"); process.exitCode = 1; } else console.log("ok   Mac: unchanged (cmd+d is Finder's Duplicate, no ask)");
if (winWords("the Trash") !== "the Trash" || winWords("your Keychain") !== "your Keychain" || keyStore() !== "your Keychain" || TRASH() !== "the Trash") { console.log("FAIL Mac: words changed"); process.exitCode = 1; } else console.log("ok   Mac: words unchanged");'''
bad = 0
tip = s.count('$("aikey").title = "Opens a secure Windows box for the key: it goes into Windows Credential Manager')
print("ok   Windows: the Paste key tooltip names Windows Credential Manager" if tip == 1 else "FAIL Windows: Paste key tooltip"); bad += tip != 1
for code in [win, mac.split("\nconst out = [];")[0] + macjs]:
    r = subprocess.run(["node", "-e", code], capture_output=True, text=True)
    print(r.stdout.strip()); bad += r.returncode != 0
    if r.stderr.strip(): print(r.stderr.strip()[:400]); bad += 1
print("ALL OK" if not bad else "FAILED")
sys.exit(1 if bad else 0)
