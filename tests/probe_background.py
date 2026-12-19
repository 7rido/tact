# Out-of-sight probe: clicks, typing, right-click, drag and drawing sent to the Antdrive Test Target
# window while it sits BEHIND other windows and another app stays in front. Nothing real is touched.
# (Dragging a "draggable" web item is left out on purpose: that starts the system's own drag and
# drop, which follows the real pointer. The helper notices it and refuses; see Stroke.swift.)
# Usage: probe_background.py [helper path]   -> prints a table and writes probe_background.json
import json, os, subprocess, sys, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hdrive import H, read_log, front_app
T = os.path.expanduser("~/AntdriveTests")
LOG = T + "/.testtarget-%d.jsonl" % os.getpid()
tt = subprocess.Popen([T + "/tools/AntdriveTestTarget", LOG, T + "/dragdrop.html"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
h = H(sys.argv[1] if len(sys.argv) > 1 else None)
rows = []
def wait_ev(name, start, timeout=3.0, pred=lambda e: True):
    t0 = time.time()
    while time.time() - t0 < timeout:
        for e in read_log(LOG)[start:]:
            if e["ev"] == name and pred(e): return e
        time.sleep(0.05)
    return None
try:
    ready = wait_ev("ready", 0, 8); assert ready, "test target did not start"
    rects = wait_ev("web_rects", 0, 8)
    pid = ready["pid"]; front0 = front_app()
    print("helper", h.call("hello")["version"], "| target pid", pid, "| app in front:", front0)
    o = h.call("observe", {"target_pid": pid, "max_side": 0, "ocr": True})
    els = {e["label"] or e["role"]: e for e in o["elements"]}
    print("observe: %d elements, %d lines read from pixels, timings %s" % (len(o["elements"]), len(o["seen"]), o["timings_ms"]))
    print("  elements:", [(e["id"], e["role"], e["label"]) for e in o["elements"] if e["role"] not in ("MenuBarItem",)][:14])
    print("  seen:", [s["text"] for s in o["seen"]][:16])
    o2 = h.call("observe", {"target_pid": pid, "max_side": 1280})
    img = o2["image"]; print("window picture:", img and (img["width"], img["height"], round(img["to_screen"], 3), img.get("crop")), o2["timings_ms"])
    def step(name, actions, ev, pred=lambda e: True, timeout=3.0, aim=None):
        n = len(read_log(LOG)); before = (read_log(LOG) or [ready])[-1]["pointer"]
        try: r = h.act(actions, target_pid=pid, settle_ms=60)
        except Exception as ex: rows.append([name, "ERROR " + str(ex)[:70], "", ""]); return None
        res = r["results"]; bad = [x for x in res if not x["ok"]]
        e = wait_ev(ev, n, timeout, pred)
        after = (e or (read_log(LOG) or [ready])[-1])["pointer"]
        moved = abs(after[0] - before[0]) + abs(after[1] - before[1])
        fr = front_app()
        rows.append([name, "yes" if e else ("refused: " + bad[0]["error"][:60] if bad else "NO (sent, nothing registered)"),
                     "no" if moved < 3 else "moved %d pt" % moved, "unchanged" if fr == front0 else "now " + fr.split("=")[-1]])
        return e
    bx, by = ready["button_origin"]; cx, cy = ready["canvas_origin"]
    step("press a button by name", {"action": "left_click", "element": els["Press me"]["id"]}, "button")
    step("click a spot (the button)", {"action": "left_click", "point": [bx + 50, by + 14]}, "button")
    step("double-click a spot", {"action": "double_click", "point": [cx + 200, cy + 200]}, "canvas_down", lambda e: e.get("clicks") == 2)
    f = els.get("Test field")
    if f:
        step("type into a field by name", {"action": "type", "element": f["id"], "text": "hello 42"}, "field", lambda e: e.get("value", "").endswith("hello 42"))
        step("shortcut then type (cmd+a, x)", [{"action": "key", "text": "cmd+a"}, {"action": "type", "text": "x"}], "field", lambda e: e.get("value") == "x")
    step("drag the box onto the target", {"action": "left_click_drag", "start_point": [cx + 60, cy + 60], "point": [cx + 345, cy + 75], "duration_ms": 500},
         "canvas_up", lambda e: e.get("box_on_target") is True)
    step("draw a line", {"action": "stroke", "shape": "line", "from_point": [cx + 40, cy + 200], "to_point": [cx + 240, cy + 260]},
         "canvas_up", lambda e: e.get("last_stroke_points", 0) > 5)
    e = step("right-click a spot", {"action": "right_click", "point": [cx + 150, cy + 150]}, "canvas_right_down")
    time.sleep(0.5)
    om = h.call("observe", {"target_pid": pid, "max_side": 0})
    mi = [x for x in om["elements"] if x["role"] == "MenuItem" and x["label"] == "Mark this spot"]
    if mi: step("pick from the right-click menu", {"action": "left_click", "element": mi[0]["id"]}, "menu_marked")
    else:
        rows.append(["pick from the right-click menu", "NO (menu not listed)", "", ""])
        h.act({"action": "key", "text": "Escape"}, target_pid=pid)
    if rects:
        wx, wy = rects["web_origin"]; R = rects["rects"]
        c = lambda k: [wx + R[k][0] + R[k][2] / 2, wy + R[k][1] + R[k][3] / 2]
        step("web page: click", {"action": "left_click", "point": c("target")}, "web_event", lambda e: e["what"].startswith("click"))
        step("web page: drag the blue box (pointer drag)", {"action": "left_click_drag", "start_point": c("box"), "point": c("target"), "duration_ms": 600},
             "web", lambda e: "Blue box on target: yes" in e.get("text", ""), 4)
        ow = h.call("observe", {"target_pid": pid, "max_side": 0})
        sl = [x for x in ow["elements"] if x["role"] == "Slider"]
        if sl: step("web page: set the slider to 70", {"action": "set_value", "element": sl[0]["id"], "value": "70"}, "web", lambda e: "Slider value: 70" in e.get("text", ""), 4)
        step("web page: right-click", {"action": "right_click", "point": c("target")}, "web_event", lambda e: e["what"].startswith("contextmenu"))
        h.act({"action": "key", "text": "Escape"}, target_pid=pid)
    h.call("release_target")
    front1 = front_app()
    print("\n%-44s | %-34s | %-12s | %s" % ("Action sent to the covered window", "Registered", "Pointer moved", "App in front"))
    for r in rows: print("%-44s | %-34s | %-12s | %s" % tuple(r))
    print("\nApp in front before:", front0, "| after:", front1, "|", "unchanged" if front0 == front1 else "CHANGED")
    json.dump({"rows": rows, "front_before": front0, "front_after": front1, "observe_ms": o["timings_ms"]}, open(T + "/probe_background.json", "w"), indent=1)
finally:
    h.close(); tt.terminate()
    try: os.remove(LOG)
    except OSError: pass
