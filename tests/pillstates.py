# The floating button's states and the ring's words, on a test helper in a stand-in home (its button
# placed away from the user's): planning, the step's words, asking, and a ring with a label, with and
# without Reduce Motion. What they look like is not checked here (pill_snapshot can draw the button).
#   python3 tests/pillstates.py "<path to a built helper binary>"
import sys, os, time, tempfile, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hdrive import H
if len(sys.argv) < 2 or not os.path.exists(sys.argv[1]): sys.exit("give the path to a built helper (never the installed one)")
ROOT = tempfile.mkdtemp(prefix="tact-pillstates-")
os.environ["ANTDRIVE_ROOT"] = ROOT; os.environ["ANTDRIVE_PILL_AT"] = "700,420"
h = H(sys.argv[1]); bad = 0
def t(name, cond, extra=""):
    global bad
    if not cond: bad += 1
    print("ok  " if cond else "FAIL", name, ("| " + str(extra)) if extra != "" else "")
def F(): return h.call("settings", {"frames": True}, timeout=8)["frames"]
for calm in (False, True):
    tag = " (Reduce Motion)" if calm else ""
    h.call("settings", {"reduce_motion": calm, "pill_scale": 1, "text_scale": 1})
    h.call("pill", {"state": "idle", "text": ""}); time.sleep(0.4); idle = F()["panel"]
    h.call("pill", {"state": "planning", "text": "Planning…"}); time.sleep(0.4); p = F()
    t("planning: the button opens with its words" + tag, p["visible"] and p["panel"][0] > idle[0] + 40 and p["label"][0] > 30, p["panel"])
    h.call("pill", {"state": "working", "text": "Clicking Save"}); time.sleep(0.1)
    h.call("pill", {"state": "working", "text": "Typing in Search"}); time.sleep(0.4); w = F()
    t("working: the step's words follow one another" + tag, w["label"][0] > p["label"][0] - 5 and w["panel"][1] == idle[1], f"{p['label']} -> {w['label']}")
    h.call("pill", {"state": "confirm", "text": "Needs your OK", "actions": [{"id": "no", "title": "Cancel"}, {"id": "yes", "title": "Do it"}]}); time.sleep(0.4); c = F()
    t("asking: the buttons show" + tag, len(c["buttons"]) == 2)
    r = h.call("highlight", {"frame": [300, 300, 80, 24], "ms": 400, "label": "Clicking Save"})
    t("a ring with words: taken, and its words given back" + tag, r.get("shown") and r.get("label") == "Clicking Save", r)
    r = h.call("highlight", {"frame": [300, 300, 80, 24], "ms": 300, "label": "x" * 80})
    t("  long words are cut to 48 characters" + tag, len(r.get("label") or "") == 48)
    r = h.call("highlight", {"frame": [300, 300, 80, 24], "ms": 300, "label": ""})
    t("  no words: a plain ring, as before" + tag, r.get("shown") and r.get("label") is None, r)
    h.call("pill", {"state": "done", "text": "Done", "fx": "done"}); time.sleep(0.3)
    h.call("pill", {"state": "idle", "text": ""}); time.sleep(0.6)
snap = ROOT + "/pill.png"
h.call("pill", {"state": "planning", "text": "Planning…"}); time.sleep(0.4)
t("the planning button can be drawn to a picture", h.call("settings", {"pill_snapshot": snap})["pill_snapshot"] and os.path.getsize(snap) > 1000)
h.call("pill", {"visible": False})
t("still answering at the end", h.call("settings", {})["pill"]["scale"] == 1)
h.close(); shutil.rmtree(ROOT, ignore_errors=True)
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
