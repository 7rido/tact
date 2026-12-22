# Where the floating button sits, and how big it is, set by hand: free placement on any display, the
# spot kept per display in pill.json, resizing (pill_resized), and standing aside (pill_avoid) from what
# Tact is about to act on. Runs a test helper in a stand-in home, so the owner's own button, settings
# and pill.json are never touched; its button shows for a few seconds near the middle of the main display.
#   python3 tests/pillplace.py "<path to a built helper binary>"
# The drags themselves can't be made without moving the real pointer: pill {drop_at} and {user_scale}
# run the same code a drag and a resize by hand end in.
import sys, os, json, time, tempfile, shutil
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hdrive import H
if len(sys.argv) < 2 or not os.path.exists(sys.argv[1]): sys.exit("give the path to a built helper (never the installed one)")
HELPER = sys.argv[1]
ROOT = tempfile.mkdtemp(prefix="tact-pillplace-")
os.environ["ANTDRIVE_ROOT"] = ROOT
os.environ.pop("ANTDRIVE_PILL_AT", None)  # this test is about where the button is put and kept
POS = ROOT + "/pill.json"
bad = 0
def t(name, cond, extra=""):
    global bad
    if not cond: bad += 1
    print("ok  " if cond else "FAIL", name, ("| " + str(extra)) if extra != "" else "")
def near(a, b, tol=1.5): return all(abs(x - y) <= tol for x, y in zip(a, b))
def inter(a, b): return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3]
def inside(a, v): return a[0] >= v[0] - 0.5 and a[1] >= v[1] - 0.5 and a[0] + a[2] <= v[0] + v[2] + 0.5 and a[1] + a[3] <= v[1] + v[3] + 0.5

def start():
    h = H(HELPER)
    h.call("settings", {"pill_scale": 1, "text_scale": 1, "orb_scale": 1, "reduce_motion": False, "pill_snap": False})
    h.call("pill", {"state": "idle", "text": "", "bubble": ""}); time.sleep(0.4)
    return h
def F(h): return h.call("settings", {"frames": True}, timeout=8)["frames"]
def events(h, name): return [e.get("data", {}) for e in h.events if e.get("event") == name]

# 1. A pill.json from before (absolute {right, bottom}) still places it.
json.dump({"right": 760, "bottom": 420}, open(POS, "w"))
h = start(); f = F(h); V = f["visible_frame"]; MAIN = f["main_display"]
g = f["glass"]
t("an older pill.json still puts it where it was", f["built"] and abs(g[0] + g[2] - 760) < 1.5 and g[2] == 36, g)

# 2. Let go in the middle of the screen: it stays there, pinned at its nearer side, and the spot is kept.
cx, cy = V[0] + V[2] * 0.35, V[1] + V[3] * 0.45
n0 = len(events(h, "pill_moved"))
h.call("pill", {"drop_at": [cx, cy]}); time.sleep(0.5)
f = F(h); g = f["glass"]
t("let go mid-screen, it stays where it was let go (no snapping to a side)", near([g[0] + g[2] / 2, g[1] + g[3] / 2], [cx, cy]), g)
t("  pinned at its left end (it is in the left half), so it grows toward the middle", f["align"] == "left", f["align"])
mv = events(h, "pill_moved")[n0:]
saved = json.load(open(POS))
t("  the page hears pill_moved, with the display", len(mv) == 1 and mv[0].get("display") == MAIN, mv)
t("  pill.json keeps it per display", saved.get("display") == MAIN and MAIN in saved.get("displays", {}) and saved["displays"][MAIN]["edge"] == "left", saved)

# 3. Let go within 24 pt of a side: it goes to that side (16 pt in). Near the top: to the top.
h.call("pill", {"drop_at": [V[0] + V[2] - 18 - 12, cy]}); time.sleep(0.5)
g = F(h)["glass"]
t("let go 12 pt from the right side, it goes to the side", abs(V[0] + V[2] - (g[0] + g[2]) - 16) < 1.5, g)
h.call("pill", {"drop_at": [cx, V[1] + 18 + 10]}); time.sleep(0.5)
g = F(h)["glass"]
t("let go 10 pt from the top, it goes to the top", abs(g[1] - V[1] - 16) < 1.5 and abs(g[0] + g[2] / 2 - cx) < 1.5, g)
h.call("pill", {"drop_at": [V[0] + V[2] + 400, V[1] + V[3] + 400]}); time.sleep(0.5)
g = F(h)["glass"]
t("let go past the screen's corner, it stays on the screen", inside(g, V), g)
# 4. Snapping as a setting: every drop goes to the nearer side, as before.
h.call("settings", {"pill_snap": True}); h.call("pill", {"drop_at": [cx, cy]}); time.sleep(0.5)
g = F(h)["glass"]
t("with pill_snap on, a drop mid-screen goes to the nearer side", abs(g[0] - V[0] - 16) < 1.5 and abs(g[1] + g[3] / 2 - cy) < 1.5, g)
h.call("settings", {"pill_snap": False})

# 4b. Asked in words ("move your button to the top right" …): pill {place, display}, and {reset}.
def edges(g): return (g[0] - V[0], V[0] + V[2] - (g[0] + g[2]), g[1] - V[1], V[1] + V[3] - (g[1] + g[3]))  # left, right, top, bottom gaps
h.call("pill", {"place": "top right"}); time.sleep(0.5); g = F(h)["glass"]; L, R, T, B = edges(g)
t("place top right: 16 pt from the right and the top", abs(R - 16) < 1.5 and abs(T - 16) < 1.5, g)
h.call("pill", {"place": "bottom left"}); time.sleep(0.5); g = F(h)["glass"]; L, R, T, B = edges(g)
t("place bottom left: 16 pt from the left and the bottom", abs(L - 16) < 1.5 and abs(B - 16) < 1.5, g)
h.call("pill", {"place": "middle"}); time.sleep(0.5); g = F(h)["glass"]
t("place middle: the middle of the screen", near([g[0] + g[2] / 2, g[1] + g[3] / 2], [V[0] + V[2] / 2, V[1] + V[3] / 2], 2), g)
h.call("pill", {"place": "away"}); time.sleep(0.5); g = F(h)["glass"]; L, R, T, B = edges(g)
t("place away: a corner of the screen", min(L, R) < 17.5 and min(T, B) < 17.5 and inside(g, V), g)
h.call("pill", {"place": "", "display": "next"}); time.sleep(0.5); g = F(h)["glass"]
t("the next display (this Mac may have one): it stays on a screen", f["built"] and g[2] > 0, g)
n0 = len(events(h, "pill_resized"))
h.call("pill", {"user_scale": 1.5}); time.sleep(0.3); h.call("pill", {"reset": True}); time.sleep(0.5)
f = F(h); g = f["glass"]; L, R, T, B = edges(g); rs = events(h, "pill_resized")[n0:]
t("reset: back at the bottom right, normal size, and the page told the size", abs(R - 16) < 1.5 and abs(B - 16) < 1.5 and rs and rs[-1].get("scale") == 1, (g, rs[-1:] if rs else rs))

# 5. Resizing by hand: 5% steps within 75%..250%, the page told once at the end, never on its own settings.
n0 = len(events(h, "pill_resized"))
h.call("pill", {"user_scale": 1.62}); time.sleep(0.4)
s = h.call("settings", {"frames": True}); f = s["frames"]
t("a resize by hand changes the size (in 5% steps)", s["pill"]["scale"] == 1.6 and f["glass"][3] == 58, f"{s['pill']['scale']} {f['glass']}")
t("  and tells the page: pill_resized {scale}", events(h, "pill_resized")[n0:] == [{"scale": 1.6}], events(h, "pill_resized")[n0:])
h.call("pill", {"user_scale": 9}); time.sleep(0.3)
t("  never past 250%", h.call("settings", {})["pill"]["scale"] == 2.5)
h.call("pill", {"user_scale": 0.1}); time.sleep(0.3)
t("  never under 75%", h.call("settings", {})["pill"]["scale"] == 0.75)
n1 = len(events(h, "pill_resized"))
h.call("settings", {"pill_scale": 1}); time.sleep(0.3)
t("  the Settings slider's size sends no pill_resized back (no echo)", len(events(h, "pill_resized")) == n1)

# 6. Standing aside: before an action on something it covers, then home when the task ends.
h.call("pill", {"drop_at": [cx, cy]}); time.sleep(0.5)
home = F(h)["glass"]
target = [home[0] - 20, home[1] - 6, home[2] + 60, home[3] + 12]  # a button under the pill
t0 = time.time(); r = h.call("pill_avoid", {"frames": [target]}); took = time.time() - t0
f = F(h); g = f["glass"]
t("pill_avoid on what it covers: it stands aside", r["dodging"] and f["dodging"] and not inter(g, [target[0] - 10, target[1] - 10, target[2] + 20, target[3] + 20]), f"{g} vs {target}")
t("  close by (just above, below or beside it), on the screen", inside(g, V) and abs(g[1] - home[1]) + abs(g[0] - home[0]) < 140, g)
t("  and answers once it is there (the panel is not still on its way)", abs(f["origin"][0] + 14 - g[0]) < 1 and took >= 0.1, f"{f['origin']} took {took:.2f}s")
r = h.call("pill_avoid", {"frames": [[V[0] + 5, V[1] + 5, 40, 20]]}); g2 = F(h)["glass"]
t("  a next target it doesn't cover: it stays where it stood aside (no hopping)", r["dodging"] and near(g2, g), g2)
h.call("pill_avoid", {}); time.sleep(0.05); f = F(h)
t("pill_avoid with nothing (the task ended): back home", not f["dodging"] and near(f["glass"], home), f["glass"])
r = h.call("pill_avoid", {"frames": [[V[0] + V[2] - 300, V[1] + 40, 120, 30]]})
t("a target far from it: it doesn't move", not r["dodging"] and near(F(h)["glass"], home))
h.call("pill", {"state": "working", "text": "Clicking the example Continue button"})  # it grows, animated...
t0 = time.time(); r = h.call("pill_avoid", {"frames": [[V[0] + V[2] - 300, V[1] + 40, 120, 30]]}); took = time.time() - t0
t("  nor waits for anything when it doesn't need to move (words changing as it goes)", not r["moved"] and took < 0.05, f"took {took:.3f}s")
h.call("pill", {"state": "idle", "text": ""}); time.sleep(0.4)
h.call("pill_avoid", {})
# The bubble counts: a target under the bubble above the pill.
h.call("pill", {"state": "done", "text": "Done", "bubble": "Here is what a reply looks like on two short lines of text.", "bubble_ms": 0}); time.sleep(0.5)
f = F(h); b = f["bubble_glass"]
r = h.call("pill_avoid", {"frames": [[b[0] + 10, b[1] + 4, 40, 16]]}); f2 = F(h)
t("a target under its reply bubble: the two stand aside together", r["dodging"] and not inter(f2["bubble_glass"], [b[0] + 10, b[1] + 4, 40, 16]) and not inter(f2["glass"], [b[0] + 10, b[1] + 4, 40, 16]), f"{b} -> {f2['bubble_glass']}")
h.call("pill_avoid", {}); h.call("pill", {"state": "idle", "bubble": ""}); time.sleep(0.4)
# Reduce Motion: it jumps (no slide), and still answers once there.
h.call("settings", {"reduce_motion": True})
t0 = time.time(); r = h.call("pill_avoid", {"frames": [target]}); took = time.time() - t0; f = F(h)
t("with Reduce Motion it moves at once (no slide) and answers straight away", r["dodging"] and took < 0.1 and abs(f["origin"][0] + 14 - f["glass"][0]) < 1, f"took {took:.3f}s")
h.call("pill_avoid", {}); h.call("settings", {"reduce_motion": False})
# A hidden button stays hidden.
h.call("pill", {"visible": False}); time.sleep(0.2)
h.call("pill_avoid", {"frames": [target]}); f = F(h)
t("a hidden button stays hidden when asked to stand aside", not f["visible"])
h.call("pill_avoid", {}); h.call("pill", {"state": "idle"}); time.sleep(0.4)

# 7. Near the top the bubble goes below; long words near a side stay on the screen.
h.call("pill", {"drop_at": [cx, V[1] + 30]}); time.sleep(0.4)
h.call("pill", {"state": "done", "text": "Done", "bubble": "A reply at the top of the screen.", "bubble_ms": 0}); time.sleep(0.5)
f = F(h)
t("at the top of the screen the bubble shows below the button", f["bubble_glass"] and f["bubble_glass"][1] > f["glass"][1] and inside(f["bubble_glass"], V), f"{f['glass']} {f['bubble_glass']}")
h.call("pill", {"state": "idle", "bubble": ""})
h.call("settings", {"pill_scale": 2.5, "text_scale": 2.5}); h.call("pill", {"drop_at": [V[0] + V[2] * 0.49, cy]}); time.sleep(0.4)
h.call("pill", {"state": "working", "text": "Step 3: clicking the Continue button at the bottom of the long example form"}); time.sleep(0.5)
g = F(h)["glass"]
t("a wide, big button stays on the screen", inside(g, V), g)
h.call("settings", {"pill_scale": 1, "text_scale": 1}); h.call("pill", {"state": "idle"}); time.sleep(0.3)

# 8. Kept across a restart, and a display that is gone.
h.call("pill", {"drop_at": [cx + 40, cy + 30]}); time.sleep(0.5)
kept = F(h)["glass"]; h.close(); time.sleep(0.5)
h = start(); f = F(h)
t("after a restart it comes back to the same spot", near(f["glass"], kept) and f["home_display"] == MAIN, f"{f['glass']} vs {kept}")
h.close(); time.sleep(0.5)
json.dump({"display": "00000000-0000-0000-0000-00000000F00D", "displays": {"00000000-0000-0000-0000-00000000F00D": {"edge": "left", "x": 300, "y": 300}}}, open(POS, "w"))
h = start(); f = F(h); g = f["glass"]
t("its display is gone and none kept for the main one: the main display's corner", f["display"] == MAIN and abs(V[0] + V[2] - (g[0] + g[2]) - 16) < 1.5 and abs(V[1] + V[3] - (g[1] + g[3]) - 16) < 1.5, g)
h.close(); time.sleep(0.5)
saved["displays"]["00000000-0000-0000-0000-00000000F00D"] = {"edge": "left", "x": 300, "y": 300}
saved["displays"][MAIN] = {"edge": "right", "x": -5000, "y": 99999}  # off the screen: brought back on
saved["display"] = "00000000-0000-0000-0000-00000000F00D"
json.dump(saved, open(POS, "w"))
h = start(); f = F(h); g = f["glass"]
t("its display is gone: on the main display, on the screen even if the spot kept there isn't", f["display"] == MAIN and inside(g, V), g)
h.call("pill", {"visible": False}); h.close()
shutil.rmtree(ROOT, ignore_errors=True)
print("ALL OK" if not bad else f"{bad} FAILED")
sys.exit(1 if bad else 0)
