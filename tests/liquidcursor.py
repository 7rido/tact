# Tact's own cursor, budding out of the floating button (LiquidCursor.swift), checked on a test helper.
# The helper runs in a stand-in home, with its button put to one side, so the owner's own button,
# settings and pill.json are never touched.
#
#   python3 tests/liquidcursor.py <built helper> [--out DIR] [--live]
#
# Without --live, nothing is clicked or typed and the real pointer is never moved. The script drives the
# pill messages the page sends (pill {state, cursor: [[x, y], ...]}) and the ring before a step
# (highlight). It checks that:
#   * the cursor buds out and waits beside the button;
#   * it glides to each target in 180-350 ms and ends on it;
#   * frames come about every 16 ms (none over 25 ms on average), with little CPU while it moves and
#     none while it waits;
#   * it merges back into the button when the task ends, or fades if the button is hidden or Reduce
#     Motion is on.
# --out DIR saves a picture of the cursor there.
#
# --live is the one live run. The repo's test window (testtarget/) opens on top, with the test button
# on it. Two real clicks go to the window (a click on its button, a double click on its canvas), each
# only after a check that the test window is what is under the spot and that nobody is using the mouse.
# The user's pointer is kept (keep_pointer: it is put back after each click), so Tact's cursor is the
# one that shows. Every other action's animation plays without its action (settings {cursor_fx}): right
# click, typing, scrolling, a drag, a shortcut, opening an app, waiting, a failure, and done. So nothing
# is typed, pressed or opened. With --out, the test window's own frame (only that: nothing else on the
# screen) is recorded to DIR/liquid-cursor.mov, and DIR/live-times.json says when each part began.
# Keep your hands off the mouse for the ~20 s it takes.
import json, os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
args = [a for a in sys.argv[1:] if not a.startswith("--")]
if not args or not os.path.exists(args[0]): sys.exit("give the path to a built helper (never the installed one)")
HELPER = os.path.abspath(args[0])
OUT = sys.argv[sys.argv.index("--out") + 1] if "--out" in sys.argv else None
LIVE = "--live" in sys.argv
if OUT: os.makedirs(OUT, exist_ok=True)
work = tempfile.mkdtemp(prefix="tact-cursor-")
# Its button stands at the right of the main display, a third of the way up, away from the user's own
# (in the live run, on the test window's lower right corner, clear of the spots clicked, so it is in the recording).
main_h = float(subprocess.run(["osascript", "-l", "JavaScript", "-e", "ObjC.import('AppKit'); $.NSScreen.screens.objectAtIndex(0).frame.size.height"], capture_output=True, text=True).stdout.strip() or 900)
main_w = float(subprocess.run(["osascript", "-l", "JavaScript", "-e", "ObjC.import('AppKit'); $.NSScreen.screens.objectAtIndex(0).frame.size.width"], capture_output=True, text=True).stdout.strip() or 1440)
PILL_AT = (570, 175) if LIVE else (main_w * 0.62, main_h * 0.3)  # Cocoa: the glass's bottom-right corner
os.environ.update(ANTDRIVE_ROOT=os.path.join(work, "root"), ANTDRIVE_NO_DISCLAIM="1", ANTDRIVE_NO_REFOCUS="1",
                  ANTDRIVE_PILL_AT=f"{PILL_AT[0]},{PILL_AT[1]}")
if LIVE and OUT: os.environ["ANTDRIVE_HL_CAPTURABLE"] = "1"  # the overlay shows in the recording
from hdrive import H, read_log

bad = 0
def t(name, ok, extra=""):
    global bad
    mark = "ok  " if ok is True else "FAIL" if ok is False else "skip"
    print(mark, name, f"| {extra}" if extra != "" else "")
    bad += ok is False
def near(p, q, tol=1.5): return p is not None and q is not None and abs(p[0] - q[0]) <= tol and abs(p[1] - q[1]) <= tol
def far(p, q): return ((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2) ** 0.5

h = H(HELPER)
def C(reset=False): return h.call("settings", {"cursor": "reset" if reset else True})["cursor"]
def pill(**a): h.call("pill", a)
def ring(p): h.call("highlight", {"frame": [p[0] - 20, p[1] - 12, 40, 24], "ms": 700})
def cpu_during(secs, fn=None):
    c0 = C()["cpu_ms"]; t0 = time.time()
    if fn: fn()
    time.sleep(max(0, secs - (time.time() - t0)))
    return (C()["cpu_ms"] - c0) / ((time.time() - t0) * 1000) * 100
h.call("settings", {"reduce_motion": False, "click_effects": True, "pill_scale": 1, "text_scale": 1, "orb_scale": 1})
pill(state="idle", text="")
time.sleep(0.6)
fr = h.call("settings", {"frames": True})["frames"]
V = fr["visible_frame"]
A = [V[0] + V[2] * 0.30, V[1] + V[3] * 0.35]
B = [V[0] + V[2] * 0.55, V[1] + V[3] * 0.55]
SPOTS = [[V[0] + V[2] * x, V[1] + V[3] * y] for x, y in [(0.2, 0.3), (0.45, 0.25), (0.35, 0.6), (0.6, 0.5), (0.25, 0.7), (0.5, 0.4)]]

if not LIVE:
    C(reset=True)
    # 1. A task starts: a drop buds out of the button and waits beside it.
    pill(state="planning", text="Planning…", cursor=[])
    time.sleep(0.15)
    s = C()
    t("as a task starts, a drop buds out of the button", s["phase"] == "budding" and s["home"] is not None, (s["phase"], s["tip"], s["home"]))
    if OUT: # pictures every 30 ms through the bud (DIR/bud-NN.png)
        for i in range(24): h.call("settings", {"cursor_snapshot": os.path.join(OUT, f"bud-{i:02d}.png")}); time.sleep(0.03)
    time.sleep(0.9)
    s = C(); home = s["home"]; d = far(s["tip"], home)
    t("  and waits beside it while the first step is planned", s["phase"] == "out" and s["home_radius"] + 10 < d < s["home_radius"] + 90 and s["opacity"] == 1, f"{round(d)} pt from the orb end, {s['phase']}")
    if OUT: t("  a picture of it", h.call("settings", {"cursor_snapshot": os.path.join(OUT, "cursor-waiting.png")}).get("cursor_snapshot") is True, os.path.join(OUT, "cursor-waiting.png"))

    # 2. Targets: the page's guesses as plan lines arrive, then the ring before the step.
    pill(state="working", text="Clicking Example One", cursor=[A, B])
    time.sleep(0.5)
    s = C()
    t("it glides to the first target the page names and ends on it", near(s["tip"], A) and not s["running"], (s["tip"], A))
    t("  in 180-350 ms", 180 <= s["glide_ms"] <= 350, s["glide_ms"])
    ring(B); time.sleep(0.5)
    s = C()
    t("the ring before a step sends it there (it has the last word)", near(s["tip"], B), (s["tip"], B))
    if OUT:
        ring(A); time.sleep(0.07)
        h.call("settings", {"cursor_snapshot": os.path.join(OUT, "cursor-gliding.png")}); time.sleep(0.4)

    # 3. Frames and CPU, gliding from spot to spot; then waiting.
    C(reset=True)
    def glides():
        for p in SPOTS: ring(p); time.sleep(0.42)
    moving = cpu_during(len(SPOTS) * 0.42, glides)
    s = C(); f = s["frames"]
    t("frames while it glides: about every 16 ms, none over 25 ms on average", f["n"] > 40 and f["avg_ms"] <= 25, f"{f['n']} frames, avg {f['avg_ms']:.1f} ms, p95 {f['p95_ms']:.1f} ms, max {f['max_ms']:.1f} ms, work {f['work_avg_ms']:.2f} ms a frame")
    t("  it ends on the last spot", near(s["tip"], SPOTS[-1]), (s["tip"], SPOTS[-1]))
    time.sleep(0.8) # (the last ring fades first: that is Highlight's drawing, not the cursor's)
    def aimed():
        for i, p in enumerate(SPOTS): pill(state="working", text=f"Spot {i}", cursor=[p]); time.sleep(0.42)
    alone = cpu_during(len(SPOTS) * 0.42, aimed)
    t("  it glides to the page's targets without a ring too", near(C()["tip"], SPOTS[-1]), C()["tip"])
    waiting = cpu_during(2.0)
    # moving: glides sent by rings (no ring is drawn while the cursor is out: the cursor's own cost);
    # alone: glides sent by pill messages, so the button's own updates (new words each time) count too.
    t(f"CPU: {moving:.1f}% of a core while it glides ({alone:.1f}% with the button's own updates), {waiting:.1f}% while it waits", moving < 8 and alone < 12 and waiting < 3,
      f"the cursor's own work: {f['work_avg_ms']:.2f} ms a frame")
    n0 = C()["frames"]["n"]; time.sleep(1.0)
    t("  no frames are drawn while it waits (the display link pauses)", C()["frames"]["n"] - n0 <= 2 and not C()["running"])

    # 4. The task ends: back into the button.
    pill(state="working", text="Working…", cursor=[[home[0] - 150, home[1] - 110]]); time.sleep(0.6) # (near the button, for the pictures)
    pill(state="done", text="Done")
    time.sleep(0.1)
    s = C()
    t("when the task ends it flies back to the button", s["phase"] == "merging", s["phase"])
    if OUT: # pictures every 30 ms through the merge (DIR/merge-NN.png)
        for i in range(20): h.call("settings", {"cursor_snapshot": os.path.join(OUT, f"merge-{i:02d}.png")}); time.sleep(0.03)
    time.sleep(0.8)
    s = C()
    t("  and merges into it", s["phase"] == "gone" and s["returned"] == "merged" and near(s["tip"], s["home"], 3), (s["phase"], s["returned"], s["tip"], s["home"]))

    # 5. Stopped while the button is hidden: it fades where it is.
    pill(state="working", text="Working…", cursor=[A]); time.sleep(1.4)
    pill(visible=False)
    time.sleep(0.5)
    s = C()
    t("with the button hidden, it fades instead", s["phase"] == "gone" and s["returned"] == "faded" and near(s["tip"], A), (s["phase"], s["returned"], s["tip"]))
    pill(visible=True, state="idle", text=""); time.sleep(0.4)

    # 6. Reduce Motion: a plain fade and slide.
    h.call("settings", {"reduce_motion": True})
    pill(state="working", text="Working…", cursor=[A]); time.sleep(0.1)
    s = C()
    t("with Reduce Motion it fades in (no goo)", s["phase"] == "out" and s["reduce_motion"], s["phase"])
    time.sleep(0.5)
    t("  and slides to the target", near(C()["tip"], A), C()["tip"])
    pill(state="idle", text=""); time.sleep(0.5)
    s = C()
    t("  and fades at the end", s["phase"] == "gone" and s["returned"] == "faded", s["returned"])
    h.call("settings", {"reduce_motion": False})

    # 7. A pill message about something else (a size, an effect) doesn't send it home mid-task.
    pill(state="working", text="Working…", cursor=[A]); time.sleep(0.9)
    pill(fx="done"); time.sleep(0.3)
    t("a pill message without a state (an effect) leaves it out", C()["phase"] == "out", C()["phase"])
    pill(state="idle", text=""); time.sleep(0.9)
    t("  and it is home again at the end", C()["phase"] == "gone")
else:
    # The one live run: every action's animation on the test window, two of them with real clicks.
    def build(src, name, code=None):
        out = os.path.join(work, name)
        if code: src = os.path.join(work, name + ".swift"); open(src, "w").write(code)
        r = subprocess.run(["swiftc", "-O", "-o", out, src], capture_output=True, text=True)
        if r.returncode: sys.exit(f"could not build {src}:\n{r.stderr[-600:]}")
        return out
    TT = build(os.path.join(HERE, "..", "testtarget", "main.swift"), "AntdriveTestTarget")
    TOOL = build(os.path.join(HERE, "handsprobe.swift"), "handsprobe")
    # The test window's own frame (top-left points), from the window server, for the recording.
    WF = build(None, "winframe", 'import CoreGraphics\nimport Foundation\nlet id = CGWindowID(CommandLine.arguments[1])!\n'
               'let l = CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]] ?? []\n'
               'if let b = l.first?[kCGWindowBounds as String] as? [String: Double] { print(Int(b["X"]!), Int(b["Y"]!), Int(b["Width"]!), Int(b["Height"]!)) }\n')
    def tool(*a): return subprocess.run([TOOL, *map(str, a)], capture_output=True, text=True, timeout=20).stdout.strip()
    def idle_s():
        # Seconds since the last real keyboard or mouse input (nothing else is read).
        for l in subprocess.run(["ioreg", "-c", "IOHIDSystem"], capture_output=True, text=True).stdout.splitlines():
            if "HIDIdleTime" in l: return int(l.split()[-1]) / 1e9
        return 99
    LOG = os.path.join(work, "tt.jsonl")
    tt = subprocess.Popen([TT, LOG, "--all-spaces", "--top"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    rec = None; marks = {}
    try:
        t0 = time.time(); ready = None
        while time.time() - t0 < 10 and not ready:
            ready = next((e for e in read_log(LOG) if e.get("ev") == "ready"), None); time.sleep(0.1)
        if not ready: sys.exit("the test window did not open")
        time.sleep(0.4)
        frame = [int(v) for v in subprocess.run([WF, str(ready["window"])], capture_output=True, text=True).stdout.split()]
        if len(frame) != 4: sys.exit("could not read the test window's frame")
        bx, by = ready["button_origin"]; cx, cy = ready["canvas_origin"]
        BTN, FIELD = [bx + 55, by + 15], [bx + 349, by + 16]
        S1, S2, S3 = [cx + 110, cy + 120], [cx + 300, cy + 150], [cx + 200, cy + 270]
        helper_pid = next((e["data"]["pid"] for e in h.events if e.get("event") == "ready"), 0)
        h.call("settings", {"keep_pointer": True})
        h.call("observe", {"max_side": 0})
        def real(action, p):
            if idle_s() < 0.8 or tool("topmost", int(p[0]), int(p[1]), tt.pid, helper_pid) != "yes": return None # (no click)
            return h.act({"action": action, "point": p}, settle_ms=60)
        def fx(**a): h.call("settings", {"cursor_fx": a})
        if OUT:
            rec = subprocess.Popen(["screencapture", "-x", "-v", "-V", "24", "-R", ",".join(map(str, frame)),
                                    os.path.join(OUT, "liquid-cursor.mov")], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(1.5)
        T0 = time.time()
        def mark(name): marks[name] = round(time.time() - T0, 2)
        C(reset=True)
        mark("bud"); pill(state="planning", text="Planning…", cursor=[]); time.sleep(1.3)
        mark("click"); pill(state="working", text="Clicking Press me", cursor=[BTN, S1]); time.sleep(0.35)
        h.call("highlight", {"frame": [BTN[0] - 55, BTN[1] - 15, 110, 30], "ms": 1100, "label": "Clicking Press me"})
        r1 = real("left_click", BTN); time.sleep(0.9)
        mark("double_click"); pill(state="working", text="Double-clicking the canvas", cursor=[S1]); time.sleep(0.3)
        h.call("highlight", {"frame": [S1[0] - 14, S1[1] - 14, 28, 28], "ms": 1100, "label": "Double-clicking the canvas"})
        r2 = real("double_click", S1); time.sleep(0.9)
        mark("right_click"); fx(action="right_click", point=S2, ms=900); time.sleep(1.1)
        mark("type"); fx(action="type", point=FIELD, ms=1300); time.sleep(1.5)
        mark("scroll"); fx(action="scroll", point=S3, scroll_direction="down", ms=900); time.sleep(1.1)
        mark("drag"); fx(action="left_click_drag", **{"from": S1, "point": S3, "duration_ms": 700}, ms=900); time.sleep(1.3)
        mark("key"); fx(action="key", text="cmd+c", ms=900); time.sleep(1.4)
        mark("open_app"); fx(action="open_app", name="Calculator", ms=900); time.sleep(1.6)
        mark("wait"); fx(action="wait", ms=1100); time.sleep(1.3)
        mark("fail"); pill(fx="fail"); time.sleep(0.6)
        mark("done"); pill(state="done", text="Done"); pill(fx="done"); time.sleep(1.8)
        mark("end")
        s = C()
        log = read_log(LOG)
        t("the real clicks landed on the test window", (r1 is None or any(e.get("ev") == "button" for e in log)) and (r2 is None or any(e.get("ev") == "canvas_down" for e in log)),
          [e.get("ev") for e in log if e.get("ev") in ("button", "canvas_down")])
        t("  (both were made: nobody at the mouse, the test window under the spots)", r1 is not None and r2 is not None)
        cl = s["clicks"]; f = s["frames"]
        t("Tact's cursor showed the clicks", cl["n"] >= 3, cl)
        t("frames: none over 25 ms on average", f["avg_ms"] <= 25, f"{f['n']} frames, avg {f['avg_ms']:.1f} ms, p95 {f['p95_ms']:.1f} ms")
        t("  it went back into the button", s["phase"] in ("merging", "gone") and s["returned"] == "merged", (s["phase"], s["returned"]))
    finally:
        if rec: rec.wait(timeout=40)
        tt.terminate()
    if OUT: json.dump(marks, open(os.path.join(OUT, "live-times.json"), "w"))
h.close()
if OUT and LIVE: print("recording:", os.path.join(OUT, "liquid-cursor.mov"))
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
