# Hands probe: shortcuts pressed as separate keys, shortcuts on other keyboard layouts, typing in chunks,
# nothing left held down, and the user's pointer put back after a click. Everything is aimed at the repo's
# own test window (testtarget/, built here); nothing real is typed into or clicked.
#   * keys and typing go out of sight (target_pid) to the test window only, never to the app in front;
#   * the modifier order is read by a tap on the test window's process only (tests/handsprobe.swift);
#   * layouts are read from installed layouts by name: the user's own layout is never switched;
#   * the pointer check is the one real click: it is made only when the test window is the frontmost
#     window under the spot, and the pointer is put back afterwards whatever happens.
# The helper runs in a stand-in home with ANTDRIVE_NO_DISCLAIM=1, so it uses the permissions of the app
# that runs this script (a terminal), and never the installed helpers.
#   python3 tests/probe_hands.py <path to antdrive-helper> [--no-pointer] [--json out.json]
# Keep your hands off the mouse and keyboard for the ~20 s it takes (your input pauses the pointer check).
import json, os, subprocess, sys, tempfile, threading, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
args = [a for a in sys.argv[1:] if not a.startswith("--")]
HELPER = os.path.abspath(args[0])
NO_POINTER = "--no-pointer" in sys.argv
JSON_OUT = sys.argv[sys.argv.index("--json") + 1] if "--json" in sys.argv else None
work = tempfile.mkdtemp(prefix="tact-hands-")
os.environ.update(ANTDRIVE_ROOT=os.path.join(work, "root"), ANTDRIVE_NO_DISCLAIM="1", ANTDRIVE_NO_REFOCUS="1")
from hdrive import H, read_log

rows, bad = [], 0
def t(name, ok, extra=""):
    global bad
    mark = "ok  " if ok is True else "FAIL" if ok is False else "skip"
    print(mark, name, f"| {extra}" if extra != "" else ""); rows.append({"check": name, "result": mark.strip(), "detail": str(extra)})
    bad += ok is False

def build(src, name):
    out = os.path.join(work, name)
    r = subprocess.run(["swiftc", "-O", "-o", out, src], capture_output=True, text=True)
    if r.returncode: sys.exit(f"could not build {src}:\n{r.stderr[-600:]}")
    return out
TT = build(os.path.join(HERE, "..", "testtarget", "main.swift"), "AntdriveTestTarget")
TOOL = build(os.path.join(HERE, "handsprobe.swift"), "handsprobe")
def tool(*a): return subprocess.run([TOOL, *map(str, a)], capture_output=True, text=True, timeout=20).stdout.strip()
def where(): return json.loads(tool("where"))
def idle_s():
    # Seconds since the last real keyboard or mouse input on this Mac (nothing is read but the time).
    out = subprocess.run(["ioreg", "-c", "IOHIDSystem"], capture_output=True, text=True).stdout
    for l in out.splitlines():
        if "HIDIdleTime" in l: return int(l.split()[-1]) / 1e9
    return 99
def wait_idle(secs=1.5, limit=45):
    # The live checks share the Mac with its user: start each when nobody has touched it for a moment
    # (someone switching apps mid-check takes keys and clicks away from the test window, which is no fault).
    t0 = time.time()
    while idle_s() < secs and time.time() - t0 < limit: time.sleep(0.25)

h = H(HELPER)
hello = h.call("hello")
print("helper", hello["version"], "| permissions", hello["permissions"])
def call(cmd, a=None):
    try: return h.call(cmd, a)
    except Exception as e: return {"error": str(e)}

# 1. Without any input: the key each shortcut presses, and how typing splits.
LAYOUTS = {"com.apple.keylayout.US": {"cmd+z": 6, "cmd+a": 0, "cmd+q": 12, "cmd+w": 13, "cmd+y": 16},
           "com.apple.keylayout.French": {"cmd+z": 13, "cmd+a": 12, "cmd+q": 0, "cmd+w": 6, "cmd+m": 41},
           "com.apple.keylayout.German": {"cmd+z": 16, "cmd+y": 6, "cmd+a": 0, "cmd+q": 12, "cmd+w": 13}}
for lid, want in LAYOUTS.items():
    r = call("keys_selftest", {"keys": list(want), "layout": lid})
    got = [c["code"] if isinstance(c, dict) else c for c in r.get("codes", [])]
    t(f"shortcuts press the key marked with their letter on {lid.split('.')[-1]}", got == list(want.values()),
      dict(zip(want, got)) if got else r.get("error", r))
r = call("keys_selftest", {"keys": ["cmd+shift+z", "shift+cmd+t", "Return", "ctrl+Page_Down"]})
order = [c.get("order") if isinstance(c, dict) else None for c in r.get("codes", [])]
t("modifiers are pressed in the order they are written", order[:2] == [[0x100000, 0x20000], [0x20000, 0x100000]], order)
t("  named keys are the same on every layout", [c.get("code") if isinstance(c, dict) else None for c in r.get("codes", [])][2:] == [36, 121], r.get("codes"))
T500 = ("The example report is ready for review, with 12 figures and 3 tables. " * 8)[:500]
r = call("keys_selftest", {"text": T500})
ch = r.get("chunks", [])
t("500 characters go out as 25 events of at most 20", "".join(ch) == T500 and len(ch) == 25 and max(map(len, ch or [""])) <= 20, len(ch))
r = call("keys_selftest", {"text": "café 👩‍💻 done\nnext\tline", "units": 6})
ch = r.get("chunks")
t("  a chunk never splits a character, and a line break or tab goes alone", ch == ["café ", "👩‍💻 ", "done", "\n", "next", "\t", "line"], ch)

# 2. Out of sight, into the test window only.
LOG = os.path.join(work, "testtarget.jsonl")
tt = subprocess.Popen([TT, LOG, "--all-spaces", "--top"], stdout=subprocess.DEVNULL, stderr=open(os.path.join(work, "testtarget.err"), "w"))
def wait_ev(name, start=0, timeout=3.0, pred=lambda e: True):
    t0 = time.time()
    while time.time() - t0 < timeout:
        for e in read_log(LOG)[start:]:
            if e["ev"] == name and pred(e): return e
        time.sleep(0.05)
    return None
def field_value(): return ([e.get("value", "") for e in read_log(LOG) if e["ev"] == "field"] or [""])[-1]
def raw_since(n, typ): return [e for e in read_log(LOG)[n:] if e["ev"] == "raw" and e.get("type") == typ]
result = {"helper": hello["version"]}
try:
    ready = wait_ev("ready", 0, 8); assert ready, "test window did not start"
    pid = ready["pid"]
    if not hello["permissions"].get("accessibility"):
        t("live checks", None, "the app running this has no Accessibility permission")
        raise SystemExit
    time.sleep(0.4)
    o = call("observe", {"target_pid": pid, "max_side": 0})
    field = next((e for e in o.get("elements", []) if e.get("label") == "Test field"), None)
    if tt.poll() is not None: t("the test window is still open", False, "it quit"); raise SystemExit(1)
    if not field:
        t("the test window's field is listed", False, o.get("error", "not found")); raise SystemExit(1)
    def act(actions, **kw):
        try: return h.act(actions, target_pid=pid, settle_ms=60, **kw)
        except Exception as e: return {"error": str(e), "results": []}

    # Modifier order, seen by a tap on the test window's process.
    wait_idle()
    act({"action": "type", "element": field["id"], "text": "x"})
    tap = subprocess.Popen([TOOL, "tap", str(pid), "4"], stdout=subprocess.PIPE, text=True)
    first = tap.stdout.readline()
    if "ready" not in first:
        t("a tap on the test window's process", None, first.strip() or "could not be made"); tap.kill(); seen = []
    else:
        n0 = len(read_log(LOG))
        act({"action": "key", "text": "cmd+shift+z"})
        time.sleep(0.4); tap.terminate()
        seen = [json.loads(l) for l in tap.stdout.read().splitlines() if l.strip()]
        seen = [e for e in seen if e["tact"]]
        steps = [(e["type"], e["code"], e["flags"]) for e in seen]
        want = [(12, 55, 0x100000), (12, 56, 0x120000), (10, 6, 0x120000), (11, 6, 0x120000), (12, 56, 0x100000), (12, 55, 0)]
        names = {10: "down", 11: "up", 12: "mod"}
        t("cmd+shift+z: cmd down, shift down, z down/up, shift up, cmd up, each its own event", steps == want,
          [f"{names.get(a, a)} {c} {hex(f)}" for a, c, f in steps])
        app_saw = [(e["type"], e.get("code")) for e in read_log(LOG)[n0:] if e["ev"] == "raw" and e.get("type") in (10, 11, 12)]
        t("  the test window got them in that order", app_saw == [(a, c) for a, c, _ in want], app_saw)
        result["modifier_events"] = steps
    r = act([{"action": "key", "text": "cmd+a"}, {"action": "type", "text": "x"}])
    time.sleep(0.3)
    t("cmd+a then typing still replaces the field's text", field_value() == "x", repr(field_value()[-30:]))

    # 500 characters, chunked (the default) and one at a time (forced by the step).
    for label, extra in (("default", {}), ("one at a time (one_by_one)", {"one_by_one": True})):
        for attempt in range(3):
            wait_idle()
            act({"action": "type", "element": field["id"], "text": ""}) # the field has the focus
            # (In one batch, after cmd+a: focusing the field again would undo the selection.)
            r = act([{"action": "key", "text": "cmd+a"}, {"action": "type", "text": T500, **extra}])
            ms = (r.get("results") or [{}, {}])[-1].get("ms")
            t0 = time.time()
            while field_value() != T500 and time.time() - t0 < 3: time.sleep(0.05)
            v = field_value()
            if v == T500: break
            print(f"  (try {attempt + 1}: {len(v)} characters landed, last real input {idle_s():.1f} s ago: trying again)")
        t(f"500 characters typed exactly ({label})", v == T500, f"{ms} ms, {len(v)} characters landed")
        result[f"type500_{'one' if extra else 'default'}_ms"] = ms

    # Nothing stays held: a button pressed with left_mouse_down is let go of when the batch fails,
    # when Tact is stopped, and when the helper goes away.
    n = len(read_log(LOG))
    r = act([{"action": "left_mouse_down"}, {"action": "key", "text": "no_such_key"}])
    time.sleep(0.4)
    t("a batch that fails after left_mouse_down lets the button go", len(raw_since(n, 1)) >= 1 and len(raw_since(n, 2)) >= 1,
      f"downs {len(raw_since(n, 1))}, ups {len(raw_since(n, 2))}")
    n = len(read_log(LOG))
    act({"action": "left_mouse_down"})
    held = call("keys_selftest", {}).get("holding")
    call("abort"); time.sleep(0.5)
    after = call("keys_selftest", {}).get("holding")
    t("Stop lets a held button go", len(raw_since(n, 2)) >= 1, f"held {held} -> {after}, ups {len(raw_since(n, 2))}")
    n = len(read_log(LOG))
    h2 = H(HELPER); h2.call("hello")
    try: h2.act({"action": "left_mouse_down"}, target_pid=pid, settle_ms=60)
    except Exception as e: print("  (second helper:", e, ")")
    h2.p.stdin.close(); h2.p.wait(timeout=10); time.sleep(0.4)
    released = [e for e in h2.events if e.get("event") == "input_released"]
    downs, ups = len(raw_since(n, 1)), len(raw_since(n, 2))
    t("a helper that goes away lets a held button go", bool(released) and downs >= 1 and ups == downs,
      f"downs {downs}, ups {ups}, said {[e['data'].get('why') for e in released]}")
    call("release_target")

    # 3. The user keeps their pointer: the one real click, on the test window only.
    if NO_POINTER:
        t("pointer put back after a click", None, "--no-pointer")
    else:
        cx, cy = ready["canvas_origin"]; spot = (cx + 200, cy + 150)
        helper_pid = next((e["data"]["pid"] for e in h.events if e.get("event") == "ready"), 0)
        top = tool("topmost", spot[0], spot[1], pid, helper_pid)
        if top != "yes":
            t("pointer put back after a click", None, f"the test window isn't frontmost at the spot ({top}): no click made")
        else:
            call("settings", {"keep_pointer": True})
            call("guard", {"armed": True})
            # Up to three tries: a hand on the mouse during a try moves the pointer for real (a helper that
            # doesn't put it back fails every time; the user's hand doesn't land on the same spot twice).
            for attempt in range(3):
                wait_idle()
                # Looked at again right before every click: only ever the test window under the spot.
                top = tool("topmost", spot[0], spot[1], pid, helper_pid)
                if top != "yes": r = {"error": f"not clicked: {top}"}; down = None; moved = 0; res = {}; took = []; break
                home = where()
                n = len(read_log(LOG)); ev0 = len(h.events)
                try: r = h.act({"action": "left_click", "point": list(spot)}, settle_ms=60)
                except Exception as e: r = {"error": str(e)}
                now = where()
                down = wait_ev("canvas_down", n, 1.5)
                took = [e for e in h.events[ev0:] if e.get("event") == "user_takeover"]
                moved = round(abs(now["x"] - home["x"]) + abs(now["y"] - home["y"]))
                res = (r.get("results") or [{}])[0]
                if moved >= 3: tool("warp", home["x"], home["y"]) # whatever the helper did, the pointer goes back
                on_spot = abs(now["x"] - spot[0]) + abs(now["y"] - spot[1]) < 3
                if moved < 3 or on_spot: break # put back, or left on the spot: either way that is the answer
                print(f"  (try {attempt + 1}: the pointer ended {moved} pt away and not on the spot: moved by hand? trying again)")
                time.sleep(1)
            if str(r.get("error", "")).startswith("not clicked"):
                t("pointer put back after a click", None, r["error"])
            else:
                t("the click landed on the test window", bool(down) and abs(down["x"] - 200) <= 3 and abs(down["y"] - 150) <= 3, down and (down["x"], down["y"]))
                t("the pointer is back where it was", moved < 3, f"{moved} pt away; click took {res.get('ms')} ms, of which moving {res.get('move_ms')} ms")
                t("  and the takeover guard didn't take it for the user", not took and r.get("stopped") != "user_takeover", took or r.get("stopped"))
                result.update(click_ms=res.get("ms"), move_ms=res.get("move_ms"), pointer_left_pt=moved)
                # The guard is really listening: a scroll of zero lines that isn't Tact's counts as the user.
                if any(e.get("event") == "guard_unavailable" for e in h.events):
                    t("  the guard was listening", None, "guard unavailable (no Input Monitoring)")
                else:
                    ev1 = len(h.events)
                    threading.Timer(0.4, lambda: tool("nudge")).start()
                    try: h.act({"action": "wait", "duration": 1.2}, settle_ms=0)
                    except Exception: pass
                    t("  the guard was listening (a zero-line scroll not from Tact stops the task)",
                      any(e.get("event") == "user_takeover" for e in h.events[ev1:]))
            call("guard", {"armed": False})
finally:
    h.close(); tt.terminate()
if JSON_OUT: json.dump({"result": result, "rows": rows}, open(JSON_OUT, "w"), indent=1)
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
