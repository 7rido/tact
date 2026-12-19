"""Runs Tact.exe's shell (built for the Mac) hidden, in a stand-in home, with the stand-in helper and
the repository's stand-in for Claude's API: the page starts, plans with the helper's model calls, and
asks before a risky step (a test run answers Cancel by itself). Nothing touches the real home.

On Windows (CI) the same run uses the real Tact.exe, WebView2 and the real helper, which looks at the
runner's own desktop: the checks that need the stand-in's scripted screen are skipped there."""
import glob, json, os, shutil, subprocess, sys, time
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = sys.argv[1]; PORT = 47993
shutil.rmtree(WORK, ignore_errors=True); HOME = WORK + "/home"; os.makedirs(HOME + "/.antdrive"); os.makedirs(WORK + "/helper")
WIN = os.name == "nt"; EXE = ".exe" if WIN else ""
shutil.copy(ROOT + "/target/debug/Tact" + EXE, WORK); shutil.copy(ROOT + "/target/debug/antdrive-helper" + EXE, WORK + "/helper")
if os.path.isdir(ROOT + "/dist/Tact-Windows/page"): shutil.copytree(ROOT + "/dist/Tact-Windows/page", WORK + "/page")
else:  # no build.sh run (CI): the repository's page, patched as build.sh does
    shutil.copytree(os.path.dirname(ROOT) + "/app", WORK + "/page")
    subprocess.check_call([sys.executable, ROOT + "/page/windows-page.py", WORK + "/page/index.html"])
json.dump({"model": "ext:anthropic:claude-opus-5-5", "speak": False, "sounds": False, "quickStart": True, "extTrust": True, "captions": True}, open(HOME + "/.antdrive/prefs.json", "w"))
json.dump([{"id": "anthropic", "name": "Claude", "kind": "anthropic", "base": f"http://127.0.0.1:{PORT}/v1",
            "models": [{"id": "claude-opus-5-5", "label": "Claude Opus 5.5", "images": True}, {"id": "claude-haiku-5-5", "label": "Claude Haiku 5.5", "images": True}]}], open(HOME + "/.antdrive/providers.json", "w"))
REQ = WORK + "/requests.jsonl"
mock = subprocess.Popen([sys.executable, "-I", ROOT + "/tests/mockclaude.py", str(PORT), REQ]); time.sleep(0.6)
tasks = ["Can you make your text bigger?", "I can hardly make out what you write to me.", "Say hello", "Move hello.txt in the test folder to the Trash", "Press the Café button", "out of sight on", "Click Send"]
PLOG = WORK + "/pill.jsonl"
# The button, as the person would use it, once the tasks have run (guide mode would change them):
# a right-click menu pick (Guide mode), then a double-click (repeat the last task, now only shown). They travel the real path: button ->
# Tact.exe -> the page, in the helper's output.
clicks = [[42000, {"ev": "pill_click", "data": {"button": "right"}}], [10, {"ev": "menu", "guide": False, "fast": False, "muted": False, "models": [], "model": ""}],
          [3000, {"ev": "pill_click", "data": {"button": "double"}}]]
# On Windows a right-click shows the real menu, which waits for a person: only the double-click there.
if WIN: clicks = [[45000, {"ev": "pill_click", "data": {"button": "double"}}]]
env = dict(os.environ, TACT_HOME=HOME, TACT_HIDDEN="1", TACT_TASK="\n".join(tasks), ANTDRIVE_TEST_KEY="test-key", ANTDRIVE_NO_REFOCUS="1",
           TACT_PILL_LOG=PLOG, TACT_TEST_PILL_EVENTS=json.dumps(clicks), TACT_TEST_MENU_PICK="guide",
           TACT_TEST_EVAL=json.dumps([[20000, 'claude.use("desktop").then(d => { d.notification.show({ body: "Tact is waiting for your OK: a test" }); d.Menu.popup([{ label: "First" }, { type: "separator" }, { label: "Pick me", click: () => d.notification.show({ body: "picked from the page menu" }) }]); })']]), TACT_TEST_POPUP_PICK="2")
app = subprocess.Popen([WORK + "/Tact" + EXE], env=env, cwd=WORK, stdout=subprocess.DEVNULL, stderr=open(WORK + "/shell.log", "w"))
def rows():
    out = []
    for f in glob.glob(HOME + "/Library/Logs/Antdrive/actions-*.jsonl"):
        for l in open(f):
            try: out.append(json.loads(l))
            except Exception: pass
    return out
t0 = time.time()
def finished(): return {r["task"].split("\n")[0] for r in rows() if "task" in r and "stats" in r}
while time.time() - t0 < 110:
    # every task by name (a repeat from the double-click must not count for one), then the button events
    if (set(tasks) <= finished() and time.time() - t0 > 52) or app.poll() is not None: break
    time.sleep(0.5)
time.sleep(1); app.terminate(); mock.terminate()
R = rows(); ui = [r["ui"] for r in R if "ui" in r]; done = {r["task"].split("\n")[0]: r for r in R if "task" in r and "stats" in r}
reqs = [json.loads(l) for l in open(REQ)] if os.path.exists(REQ) else []
bad = 0
def t(name, ok, extra="", stub_screen=False, mac_hooks=False):
    global bad
    if stub_screen and WIN: print("skip", name, "(needs the stand-in helper's scripted screen)"); return
    if mac_hooks and WIN: print("skip", name, "(needs the Mac test build's menu and script hooks)"); return
    bad += 0 if ok else 1; print("ok  " if ok else "FAIL", name, ("| " + str(extra)[:200]) if extra != "" else "")
say = lambda i: next((r.get("say", "") for r in R if "task" in r and "stats" in r and r["task"].split("\n")[0] == tasks[i]), "(did not finish)")
t("page started its helper through the shell", any("helper windows v1.7.0-windows" in u for u in ui), ui[:4])
t("task 1 (no model) finished", "130%" in say(0) or "bigger" in say(0).lower(), say(0))
t("task 2 used the model through the helper", any(q.get("path") == "/v1/messages" for q in reqs) and say(1) != "(did not finish)", say(1))
t("task 3 answered", say(2) != "(did not finish)", say(2))
asked = [r["selftest_asked"] for r in R if "selftest_asked" in r]
acts = [r for r in R if "action" in r]
t("task 4, file access with no home folder given to the stand-in: refused, nothing done", any(a["action"].get("action") == "files" and not a["result"]["ok"] for a in acts), say(3), stub_screen=True)
t("task 6, clicking Send: asked first (the test answered Cancel), never clicked", any("Send" in a for a in asked) and not any(a["action"].get("action") == "left_click" and a["action"].get("element") == "e3" and a["result"].get("ok") for a in acts), asked or say(6), stub_screen=True)
plans = [q for q in reqs if q.get("path") == "/v1/messages" and "windows_rule" in q and q.get("task") != "(a short question)"]  # planning calls (not side questions)
t("the planner was told it's on a Windows PC (page patch)", plans and all(q["windows_rule"] for q in plans), [(q.get("task", "")[:30], q.get("windows_rule")) for q in plans][:4])
t("the model's own words are left as they are (only Tact's own sentences use Windows words)", any("Nothing went to the Trash" in u for u in ui), [u for u in ui if "stand-in" in u][:2])
t("calls to the stand-in API well formed", reqs and all(not q.get("problems") for q in reqs), [q.get("problems") for q in reqs if q.get("problems")])
P = [json.loads(l) for l in open(PLOG)] if os.path.exists(PLOG) else []
cmds = [p["v"] for p in P if p["kind"] == "pill"]; evs = [p["v"] for p in P if p["kind"] == "event"]
states = [c.get("state") for c in cmds]
t("the page drives the button (Tact.exe draws it now)", len(cmds) > 3 and "working" in states, sorted(set(s for s in states if s)))
# A test run answers its own questions (Cancel) before showing them, so the button's "Needs your OK"
# state can't come up here: tests/pill_compare.py draws that one (4-asking).
t("no button click said yes to anything", not any(e.get("data", {}).get("button") == "yes" for e in evs))
t("menu pick reached the page: Guide mode turned on", any(e.get("event") == "pill_menu" for e in evs) and any(c.get("guide") is True for c in cmds), [c.get("guide") for c in cmds][-3:], mac_hooks=True)
t("double-click reached the page (repeat the last task)", any(e.get("data", {}).get("button") == "double" for e in evs) and any("again (double-click)" in u or "no task of mine" in u.lower() for u in ui), [u for u in ui if "double" in u][:2])
t("the button's answers went back to the page", any(e.get("event") == "pill_click" for e in evs))
marks = [p["v"] for p in P if p["kind"] == "mark"]; fx = [p["v"] for p in P if p["kind"] == "fx"]
print("     marks:", sorted({m["cmd"] for m in marks}), "| click ripples:", len(fx))
t("marks (live captions, guide mode) were answered by Tact.exe, not the helper", any(m["cmd"] == "draw" and m["args"].get("items") for m in marks) and (WIN or any(m["cmd"] == "draw_clear" for m in marks)), [m["cmd"] for m in marks][:5])
ov = [p["v"].get("ev") for p in P if p["kind"] == "overlay"]
t("the marks window loaded, drew and went idle (then hides), no script errors", "ready" in ov and "idle" in ov and "error" not in ov, [p["v"] for p in P if p["kind"] == "overlay"][:6])
t("out of sight is turned down plainly on Windows", "isn't available on Windows" in say(5), say(5))
t("task 5, a plain click: done, and its ripple went to Tact.exe's marks", say(4) != "(did not finish)" and any("ripple" in f for f in fx), (say(4), fx[:2]), stub_screen=True)
notes = [p["v"] for p in P if p["kind"] == "notify"]
t("a notification from the page reaches Tact.exe (shown from the notification-area icon on Windows)", any(n["body"] == "Tact is waiting for your OK: a test" for n in notes), notes[:3], mac_hooks=True)
t("the page's own right-click menu: shown natively, and a pick runs the page's callback", any(p["kind"] == "popup" and p["v"]["items"] == 3 for p in P) and any(n["body"] == "picked from the page menu" for n in notes), notes[:3], mac_hooks=True)
err = [u for u in ui if u.startswith("error") or "Error" in u]
t("no page errors", not err, err[:3])
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
