# Dialog probe: a button whose press opens a modal alert, on the repo's own test window (testtarget/,
# built here, started with --dialog). Checks, for each helper given:
#   * the press goes through accessibility once: AXPress answers only when the alert is closed
#     (.cannotComplete), and the step must count that as pressed instead of falling through to a click
#     (out of sight that click is refused, and the step fails although the alert opened); Tact-tagged
#     left mouse downs at the button are also counted by a tap on the test window's process;
#   * the observation then carries the alert's words: "dialog": {"title": ..., "text": ...}. (The test
#     window itself is a panel, which macOS calls a dialog too, so before and after the alert "dialog"
#     may hold the test window's own words: only the alert's are checked for.);
#   * the alert is closed again by pressing its Cancel button.
# Everything goes out of sight (target_pid) to the test window only: the pointer and the app in front
# stay yours, nothing is typed. The helpers run in a stand-in home with ANTDRIVE_NO_DISCLAIM=1 (they use
# the permissions of the app that runs this script) and never the installed helpers.
#   python3 tests/probe_dialog.py <path to antdrive-helper> [<another helper, e.g. one built from main> ...]
import json, os, subprocess, sys, tempfile, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
HELPERS = [os.path.abspath(a) for a in sys.argv[1:]]
if not HELPERS: sys.exit("give the path to a built helper (never the installed one)")
work = tempfile.mkdtemp(prefix="tact-dialog-")
os.environ.update(ANTDRIVE_ROOT=os.path.join(work, "root"), ANTDRIVE_NO_DISCLAIM="1", ANTDRIVE_NO_REFOCUS="1")
from hdrive import H, read_log

bad = 0
def t(name, ok, extra=""):
    global bad
    print("ok  " if ok is True else "FAIL" if ok is False else "skip", name, f"| {extra}" if extra != "" else "")
    bad += ok is False

def build(src, name):
    out = os.path.join(work, name)
    r = subprocess.run(["swiftc", "-O", "-o", out, src], capture_output=True, text=True)
    if r.returncode: sys.exit(f"could not build {src}:\n{r.stderr[-600:]}")
    return out
TT = build(os.path.join(HERE, "..", "testtarget", "main.swift"), "AntdriveTestTarget")
TOOL = build(os.path.join(HERE, "handsprobe.swift"), "handsprobe")
LOG = os.path.join(work, "testtarget.jsonl")
tt = subprocess.Popen([TT, LOG, "--all-spaces", "--top", "--dialog"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
def events(name, start=0): return [e for e in read_log(LOG)[start:] if e["ev"] == name]
def wait_ev(name, start=0, timeout=4.0):
    t0 = time.time()
    while time.time() - t0 < timeout:
        got = events(name, start)
        if got: return got[0]
        time.sleep(0.05)
    return None
try:
    ready = wait_ev("ready", 0, 8)
    if not ready: sys.exit("the test window did not start")
    pid = ready["pid"]
    time.sleep(0.5)
    for path in HELPERS:
        h = H(path)
        hello = h.call("hello")
        name = f"{path} ({hello['version']})"
        print("\n#", name)
        if not hello["permissions"].get("accessibility"):
            t("live checks", None, "the app running this has no Accessibility permission"); h.close(); continue
        o = h.call("observe", {"target_pid": pid, "max_side": 0})
        ask = next((e for e in o.get("elements", []) if e.get("label") == "Open dialog"), None)
        t("the test window's Open dialog button is listed", ask is not None, [e.get("label") for e in o.get("elements", [])][:8])
        is_alert = lambda d: isinstance(d, dict) and "Keep the example draft?" in json.dumps(d)
        t("  no alert before it is pressed", not is_alert(o.get("dialog")), o.get("dialog"))
        if not ask: h.close(); continue
        cx, cy = ask["frame"][0] + ask["frame"][2] / 2, ask["frame"][1] + ask["frame"][3] / 2
        tap = subprocess.Popen([TOOL, "tap", str(pid), "12"], stdout=subprocess.PIPE, text=True)
        if "ready" not in tap.stdout.readline():
            t("a tap on the test window's process", None, "could not be made"); tap.kill(); h.close(); continue
        n0 = len(read_log(LOG))
        t0 = time.time()
        try: r = h.act({"action": "left_click", "element": ask["id"]}, target_pid=pid, settle_ms=60, cursor_speed=0)
        except Exception as e: r = {"error": str(e)}
        took = time.time() - t0
        opened = wait_ev("dialog_opened", n0, 3)
        time.sleep(0.6)
        o = h.call("observe", {"target_pid": pid, "max_side": 0})
        tap.terminate()
        seen = [json.loads(l) for l in tap.stdout.read().splitlines() if l.strip().startswith("{")]
        at_button = [e for e in seen if e.get("type") == 1 and e.get("tact") and abs(e.get("x", -99) - cx) <= 12 and abs(e.get("y", -99) - cy) <= 12]
        res = (r.get("results") or [{}])[0]
        t("the press is one step that succeeds", res.get("ok") is True, f"{res} in {took:.1f} s")
        t("  the alert opened once", opened is not None and len(events("dialog_opened", n0)) == 1, len(events("dialog_opened", n0)))
        t("  no click followed at the button (no second press)", len(at_button) == 0, f"{len(at_button)} Tact click(s) at the button")
        d = o.get("dialog")
        print("     dialog:", json.dumps(d), "| window.modal:", (o.get("window") or {}).get("modal"))
        t("the observation carries the alert: dialog {title, text}", isinstance(d, dict) and set(d) == {"title", "text"}
          and "Keep the example draft?" in d.get("title", "") and "not saved yet" in d.get("text", "") and len(d.get("text", "")) <= 401, d)
        cancel = next((e for e in o.get("elements", []) if e.get("label") == "Cancel" and e.get("role") == "Button"), None)
        if cancel:
            try: h.act({"action": "left_click", "element": cancel["id"]}, target_pid=pid, settle_ms=60, cursor_speed=0)
            except Exception as e: print("     cancel:", e)
        closed = wait_ev("dialog_closed", n0, 4)
        t("  pressing its Cancel button closes it", closed is not None and closed.get("answer") == "Cancel", closed)
        o = h.call("observe", {"target_pid": pid, "max_side": 0})
        t("  and the alert is gone from the next observation", not is_alert(o.get("dialog")), o.get("dialog"))
        h.close()
        if closed is None: break  # an alert left open: the next helper would see it; stop here
finally:
    tt.terminate()
    try: tt.wait(timeout=5)
    except Exception: tt.kill()
print("\nALL OK" if not bad else f"\n{bad} FAILED"); sys.exit(1 if bad else 0)
