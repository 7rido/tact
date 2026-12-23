# The person's own pointer held in Tact's button while Tact hears a command or acts (RealPointer.swift,
# LiquidCursor.swift), checked on a test helper with ANTDRIVE_POINTER_DRYRUN=1: nothing is really
# hidden, moved or shown, each would-be hide, show and move is written to a log, and the state is read
# back. Every path must end with the pointer shown, the hides and shows balanced: a task that ends, a
# stop, the person's own mouse, private mode, keeping the pointer, a hidden button and the helper quitting.
# (The person's real mouse is left out of the dry run (Guard.swift), so using the Mac meanwhile doesn't matter;
# the takeover is simulated with pointer_person instead.)
#   python3 tests/pointerbubble.py <built helper> [--live [--out DIR]]
# --live is the one live run, on the repo's test window only, with the pointer really hidden: the
# pointer is moved onto the test window, goes into the button while a made-up command comes in, Tact
# clicks the test window's button, and the pointer comes back out to where it was, shown. Afterwards it
# is put back where you had it. With --out, the test window's own frame is recorded to DIR/pointer.mov.
# Keep your hands off the mouse for the ~10 s it takes (your own move would show it at once, as it should).
import os, sys, time, tempfile, subprocess, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
if len(sys.argv) < 2 or not os.path.exists(sys.argv[1]): sys.exit("give the path to a built helper (never the installed one)")
work = tempfile.mkdtemp(prefix="tact-pointer-")
LOG = os.path.join(work, "pointer.log")
LIVE = "--live" in sys.argv
OUT = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else None
os.environ.update(ANTDRIVE_ROOT=os.path.join(work, "root"), ANTDRIVE_NO_DISCLAIM="1", ANTDRIVE_NO_REFOCUS="1",
                  ANTDRIVE_POINTER_LOG=LOG, ANTDRIVE_PILL_AT="570,175" if LIVE else "900,300")
if not LIVE: os.environ["ANTDRIVE_POINTER_DRYRUN"] = "1"
if LIVE and OUT: os.environ["ANTDRIVE_HL_CAPTURABLE"] = "1"
from hdrive import H
bad = 0
def t(name, ok, extra=""):
    global bad
    bad += not ok
    print("ok  " if ok else "FAIL", name, f"| {extra}" if extra != "" else "")
def log(): return open(LOG).read().split() if os.path.exists(LOG) else []
h = H(sys.argv[1])
def P(): return h.call("settings", {"cursor": True})["cursor"]["pointer"]
def pill(**a): h.call("pill", a)
def balanced(p): return not p["hidden"] and p["hides"] == p["shows"]
h.call("settings", {"reduce_motion": False, "keep_pointer": False})
pill(state="idle", text=""); time.sleep(0.5)
t("hiding is possible here" + ("" if LIVE else " (dry run)"), P()["can_hide"])
if LIVE:
    HERE = os.path.dirname(os.path.abspath(__file__))
    def build(src, name, code=None):
        out = os.path.join(work, name)
        if code: src = os.path.join(work, name + ".swift"); open(src, "w").write(code)
        r = subprocess.run(["swiftc", "-O", "-o", out, src], capture_output=True, text=True)
        if r.returncode: sys.exit(f"could not build {src}:\n{r.stderr[-600:]}")
        return out
    from hdrive import read_log
    TT = build(os.path.join(HERE, "..", "testtarget", "main.swift"), "AntdriveTestTarget")
    TOOL = build(os.path.join(HERE, "handsprobe.swift"), "handsprobe")
    WF = build(None, "winframe", 'import CoreGraphics\nimport Foundation\nlet id = CGWindowID(CommandLine.arguments[1])!\n'
               'let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []\n'
               'if let b = l.first?[kCGWindowBounds as String] as? [String: Double] { print(Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!)) }\n')
    def tool(*a): return subprocess.run([TOOL, *map(str, a)], capture_output=True, text=True, timeout=20).stdout.strip()
    TLOG = os.path.join(work, "tt.jsonl")
    tt = subprocess.Popen([TT, TLOG, "--all-spaces", "--top"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    orig = None; rec = None
    try:
        t0 = time.time(); ready = None
        while time.time() - t0 < 10 and not ready:
            ready = next((e for e in read_log(TLOG) if e.get("ev") == "ready"), None); time.sleep(0.1)
        if not ready: sys.exit("the test window did not open")
        time.sleep(0.4)
        frame = [int(v) for v in subprocess.run([WF, str(ready["window"])], capture_output=True, text=True).stdout.split()]
        bx, by = ready["button_origin"]; cx, cy = ready["canvas_origin"]
        BTN, W = [bx + 55, by + 15], [cx + 140, cy + 140]
        hpid = next((e["data"]["pid"] for e in h.events if e.get("event") == "ready"), 0)
        h.call("observe", {"max_side": 0})
        orig = json.loads(tool("where"))
        tops = [tool("topmost", int(q[0]), int(q[1]), tt.pid, hpid) for q in (BTN, W)]
        ok_spots = all(x == "yes" for x in tops)
        t("the test window is what is under the spots (else nothing is done)", ok_spots, tops)
        if ok_spots:
            if OUT:
                rec = subprocess.Popen(["screencapture", "-x", "-v", "-C", "-V", "11", "-R", ",".join(map(str, frame)), os.path.join(OUT, "pointer.mov")],
                                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                time.sleep(1.5)
            h.act({"action": "mouse_move", "point": W}, settle_ms=60); time.sleep(0.6)  # (the person's pointer, on the test window)
            pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(1.4)
            p = P(); t("a command coming in: the pointer is hidden, in the button", p["hidden"] and p["in"], p)
            pill(state="working", text="Clicking Press me", cursor=[BTN], pointer="bubble"); time.sleep(0.5)
            h.call("highlight", {"frame": [BTN[0] - 55, BTN[1] - 15, 110, 30], "ms": 900, "label": "Clicking Press me"})
            h.act({"action": "left_click", "point": BTN}, settle_ms=60); time.sleep(0.7)
            t("Tact clicked the test window's button", any(e.get("ev") == "button" for e in read_log(TLOG)))
            t("  with the pointer still hidden", P()["hidden"])
            pill(state="done", text="Done"); time.sleep(3.2)
            now = json.loads(tool("where")); p = P()
            t("when it is done the pointer is shown again, where it was (not on the button)", balanced(p) and abs(now["x"] - W[0]) < 3 and abs(now["y"] - W[1]) < 3,
              (now, W, p))
    finally:
        if rec: rec.wait(timeout=30)
        RLOG = log()
        h.close(); tt.terminate()
        if orig: tool("warp", orig["x"], orig["y"]) # (where you had it)
    print("pointer log:", RLOG)
    print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)

# 1. A command comes in: hidden, and the drop flows into the button.
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.15)
p = P(); c = h.call("settings", {"cursor": True})["cursor"]
t("a command coming in: the person's pointer is hidden and held in the button", p["hidden"] and p["in"] and p["home"] is not None, p)
t("  it turns into Tact's cursor and flows into the button", c["phase"] == "merging", c["phase"])
time.sleep(1.0)
t("  once there, the hidden pointer waits in the button", "move" in log()[-2:] or any(x.startswith("move") for x in log()), log()[-3:])
# 2. The task acts: still hidden, Tact's cursor out.
pill(state="working", text="Clicking Example", cursor=[[500, 400]], pointer="bubble"); time.sleep(1.3)
t("while the task acts it stays hidden; Tact's cursor is out", P()["hidden"] and h.call("settings", {"cursor": True})["cursor"]["phase"] == "out")
# 3. Done: back into the button, then out to where the person had it, and shown.
home = P()["home"]
pill(state="done", text="Done"); time.sleep(0.5)
t("done: still hidden while Tact's cursor goes back into the button", P()["hidden"])
time.sleep(2.6)
p = P(); L = log()
t("  then it comes out of the button and is shown where the person had it", balanced(p) and not p["in"] and L[-1] == "show", (p, L[-3:]))
t("  (moved to that spot first, not left on the button Tact clicked)", L[-2] == f"{int(home[0])},{int(home[1])}" or L[-3:-1] == ["move", f"{int(home[0])},{int(home[1])}"], (home, L[-4:]))
# 4. The person takes the mouse: shown at once, and not hidden again for that command.
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.3)
h.call("settings", {"pointer_person": True}); time.sleep(0.05)
p = P()
t("the person's own mouse shows it at once", balanced(p) and p["person"], p)
pill(state="working", text="Working…", cursor=[], pointer="bubble"); time.sleep(0.3)
t("  and the same command doesn't hide it again", not P()["hidden"])
pill(state="idle", text=""); time.sleep(0.5)
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.2)
t("  a new command does", P()["hidden"])
# 4b. The helper hangs while it's hidden: the watchdog shows it within about 2.5 s.
h.call("settings", {"pointer_hang_ms": 3500}); time.sleep(3.8)
p = P()
t("a hang while hidden: the watchdog shows it again", not p["hidden"] and "watchdog" in log(), (p, log()[-3:]))
# 5. Stopped mid-way (the page stops asking): shown within about 2 s.
pill(state="idle", text=""); time.sleep(2.6)
t("stopped: shown again, balanced", balanced(P()), P())
# 6. Never: private mode, keeping the pointer, a hidden button.
h.call("privacy", {"apps": ["com.example.notes"]})
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.2)
t("never hidden in private mode", not P()["hidden"])
h.call("privacy", {"apps": []}); pill(state="idle", text=""); time.sleep(0.3)
h.call("settings", {"keep_pointer": True})
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.2)
t("never hidden when the person keeps their pointer", not P()["hidden"])
h.call("settings", {"keep_pointer": False}); pill(state="idle", text=""); time.sleep(0.3)
pill(visible=False, state="listening", text="", pointer="bubble"); time.sleep(0.2) # (as a page that asked by mistake would)
t("never hidden while the button is hidden", not P()["hidden"])
pill(visible=True, state="idle", text=""); time.sleep(0.4)
# 7. Reduce Motion: shown straight back where it was, no glide.
h.call("settings", {"reduce_motion": True})
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.2)
pill(state="idle", text=""); time.sleep(1.6)
t("with Reduce Motion it comes back too", balanced(P()), P())
h.call("settings", {"reduce_motion": False})
# 8. The helper quits while it is hidden: shown on the way out.
pill(state="listening", text="Listening…", pointer="bubble"); time.sleep(0.3)
t("(hidden before the helper goes away)", P()["hidden"])
h.p.stdin.close(); h.p.wait(timeout=10)
L = log()
t("the helper going away shows it again", L[-1] == "show" and L.count("hide") == L.count("show"), (L.count("hide"), L.count("show"), L[-2:]))
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
