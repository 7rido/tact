"""Drives a helper over its JSON lines and checks the answers' shapes. Runs against the stand-in
backend on a Mac (target/debug/antdrive-helper) or the real one on a PC (antdrive-helper.exe):
on a PC it only looks (hello, observe) and presses nothing unless --act is given."""
import json, os, subprocess, sys, tempfile, time
exe = sys.argv[1]
act = "--act" in sys.argv
env = dict(os.environ)
if "stub" in sys.argv:  # the stand-in's home folder and Recycle Bin (files.rs); the real one uses the user's folder
    TMP = tempfile.mkdtemp(prefix="tact-smoke-"); os.makedirs(TMP + "/home/Documents"); env.update(TACT_TEST_HOME=TMP + "/home", TACT_TEST_TRASH=TMP + "/bin")
p = subprocess.Popen([exe], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1, env=env)
n = 0
EVENTS = []
def call(cmd, **args):
    global n; n += 1; p.stdin.write(json.dumps({"id": n, "cmd": cmd, "args": args}) + "\n"); p.stdin.flush()
    while True:
        m = json.loads(p.stdout.readline())
        if m.get("id") == n: return m
        if "event" in m: EVENTS.append(m)
fails = 0
def check(name, cond, got=None):
    global fails
    print(("PASS " if cond else "FAIL ") + name + ("" if cond else f"  got {json.dumps(got)[:300]}"))
    fails += 0 if cond else 1
ready = json.loads(p.stdout.readline()); check("ready event", ready.get("event") == "ready", ready)
h = call("hello"); check("hello", h["ok"] and h["result"]["protocol"] == 1 and h["result"]["impl"] == "windows", h)
# Started on its own (not by Tact.exe, which draws the floating button), the helper must not claim the
# button (1.7+), or the page would put its questions on a button nobody draws.
check("version without Tact.exe's button is 1.6", str(h["result"]["version"]).startswith("1.6"), h["result"]["version"])
o = call("observe", max_side=1280); r = o.get("result", {})
check("observe shape", o["ok"] and all(k in r for k in ["frame_id", "elements", "image", "app", "map", "elements_hash"]), o)
check("elements have ids", all(e["id"].startswith("e") and len(e["frame"]) == 4 for e in r.get("elements", [])), r.get("elements"))
oc = call("observe", max_side=0, ocr=True); sn = oc.get("result", {}).get("seen")
check("observe with ocr: seen is a list of s-ids with frames", oc["ok"] and isinstance(sn, list) and all(w["id"].startswith("s") and len(w["frame"]) == 4 and w["text"] for w in sn), oc)
check("no password values", all(not (e["role"] == "SecureTextField" and "value" in e) for e in r.get("elements", [])))
for c in ["session_state", "a11y_state", "voices", "stt_locales", "settings", "watch"]:
    x = call(c); check(c, x["ok"], x)
check("unknown cmd refused", not call("nope")["ok"])
w = call("watch", on=True, max_side=1280, film=True)
check("watch answers (the stand-in has no screen, so it isn't watching)", w["ok"] and "watching" in w["result"], w)
rs = call("region_sig", rect=[0, 0, 100, 100]); check("region_sig answers", rs["ok"] and "sig" in rs["result"] and "seq" in rs["result"], rs)
check("region_sig needs a rect", not call("region_sig")["ok"])
if "stub" in sys.argv:  # show me once, fed by the stand-in's test input (the PC feeds it from the hooks)
    rc = call("record", on=True); check("record starts", rc["ok"] and rc["result"]["recording"] is True, rc)
    del EVENTS[:]
    call("debug_demo_input", steps=[{"click": "New"}, {"key": "h"}, {"key": "i"}, {"key": "s", "ctrl": True}, {"named": "Return"},
                                    {"click": "Password", "secure": True}, {"key": "x"}, {"key": "y"}, {"click": "Sign in"}, {"scroll": "down"}])
    rc = call("record", on=False); check("record stops", rc["ok"] and rc["result"]["recording"] is False, rc)
    got = [(e["data"]["kind"], e["data"].get("label") or e["data"].get("text") or e["data"].get("why") or e["data"].get("direction")) for e in EVENTS if e["event"] == "demo_step"]
    check("show me once: the steps, with the password never kept", got == [("click", "New"), ("type", "hi"), ("key", "cmd+s"), ("key", "Return"),
        ("click", "Password"), ("hidden", "typing in a password field"), ("click", "Sign in"), ("scroll", "down")], got)
    call("privacy", apps=["other.exe"]); call("record", on=True); del EVENTS[:]
    call("debug_demo_input", steps=[{"click": "New"}, {"key": "a"}, {"key": "b"}]); call("record", on=False); call("privacy", apps=[])
    got = [e["data"].get("why") for e in EVENTS if e["event"] == "demo_step"]
    check("show me once in private mode: only 'not recorded' notes", got == ["a click in an app that private mode hides", "typing in an app that private mode hides"], got)
# Private mode with an app that isn't the one in front: nothing of it is seen, nothing is touched.
pr = call("privacy", apps=["tact-no-such-app.exe"]); check("private mode turns on", pr["ok"] and pr["result"]["on"] and pr["result"]["apps"] == ["tact-no-such-app.exe"], pr)
o2 = call("observe", max_side=0, ocr=True); r2 = o2.get("result", {})
check("private: the app in front is only a placeholder (no name, elements, text or words)", o2["ok"] and r2["app"].get("private") is True and not r2["elements"] and not r2["texts"] and not r2["seen"], o2)
pb = call("act", actions=[{"action": "key", "text": "ctrl+c"}])["result"]["results"]
check("private: no keys into an app that isn't shared", pb[0]["ok"] is False and "private mode" in pb[0]["error"], pb)
pb = call("act", actions=[{"action": "files", "op": "list", "path": "~"}])["result"]["results"]
check("private: file access is off", pb[0]["ok"] is False and "private mode" in pb[0]["error"], pb)
pb = call("act", actions=[{"action": "open_app", "name": "calculator"}])["result"]["results"]
check("private: opening an app that isn't shared is refused", pb[0]["ok"] is False and "private mode" in pb[0]["error"], pb)
pr = call("privacy", apps=[]); check("private mode turns off", pr["ok"] and pr["result"]["on"] is False, pr)
check("seen again once it's off", call("observe", max_side=0)["result"]["app"].get("private") is None)
if "stub" in sys.argv:  # the stand-in's app picked: seen as usual, and a click goes through
    call("privacy", apps=["StandIn.exe"]); o3 = call("observe", max_side=0)
    check("private: a picked app is seen as usual", o3["result"]["app"].get("private") is None and o3["result"]["elements"], o3)
    pb = call("act", actions=[{"action": "left_click", "element": "e1"}])["result"]["results"]
    check("private: clicks in a picked app go through", pb[0]["ok"], pb)
    call("privacy", apps=[])
check("out of sight refused", not call("act", actions=[{"action": "wait", "duration": 0}], target_pid=42)["ok"])
rc = call("record", on=True); check("record answers", rc["ok"] and rc["result"]["recording"] is True, rc); call("record", on=False)
def batch(actions):
    r = call("act", actions=actions); return r["result"]["results"] if r["ok"] else r
# Files: limits and dry runs only, so this changes nothing (safe in the look-only run too).
F = lambda **x: batch([{"action": "files", **x}])[0]
r = F(op="list", path="~"); check("files: the home folder lists", r["ok"] and isinstance(r["output"]["items"], list), r)
check("files: no AppData or dot folders listed", r["ok"] and not any(i["name"].lower() == "appdata" or i["name"].startswith(".") for i in r["output"]["items"]))
for what, x in [("outside the home folder", dict(op="list", path="C:/Windows")), ("AppData", dict(op="list", path="~/AppData")),
                ("Documents to the Recycle Bin", dict(op="trash", path="~/Documents", dry=True)), ("making a .bat file", dict(op="write", path="~/tact-check.bat", text="x", dry=True)),
                ("a :stream name", dict(op="write", path="~/tact-check.txt:s", text="x", dry=True)), ("going up and out", dict(op="list", path="~/../.."))]:
    r = F(**x); check(f"files refuse {what}", not r["ok"], r)
r = F(op="write", path="~/tact-check-never-written.txt", text="x", dry=True)
check("files: a dry run says what it would do, and writes nothing", r["ok"] and r["output"]["would"] == "write" and r["output"]["path"] == "~/tact-check-never-written.txt", r)
if not act and "stub" not in sys.argv:
    print("look-only run: no input sent"); 
else:
    res = batch([{"action": "key", "text": "ctrl+enter"}, {"action": "key", "text": "cmd+c"}])
    check("ctrl+enter refused, then not executed", res[0]["ok"] is False and "cmd" in res[0]["error"] and res[1]["error"].startswith("Not executed"), res)
    res = batch([{"action": "key", "text": "shift+forward_delete"}]); check("shift+delete refused", res[0]["ok"] is False, res)
    res = batch([{"action": "open_url", "url": "file:///C:/Windows/System32/calc.exe"}]); check("file url refused", res[0]["ok"] is False, res)
    res = batch([{"action": "open_app", "name": "powershell"}]); check("shell apps refused", res[0]["ok"] is False, res)
    res = batch([{"action": "screenshot"}, {"action": "wait", "duration": 0}]); check("screenshot ends batch", res[0]["ok"] and not res[1]["ok"], res)
    if "stub" in sys.argv:
        res = batch([{"action": "left_click", "element": "e1"}, {"action": "key", "text": "cmd+enter"}]); check("click + cmd+enter run", all(x["ok"] for x in res), res)
k = call("key_status", items=[{"provider": "deepseek", "base_url": "https://api.deepseek.com"}]); check("key_status", k["ok"] and k["result"]["has"].get("deepseek") is False, k)
call("shutdown"); p.wait(5)
print("all passed" if fails == 0 else f"{fails} failed"); sys.exit(1 if fails else 0)
