import sys, os, json, time
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
os.environ["ANTDRIVE_PILL_AT"] = "900,300"
from hdrive import H
h = H(sys.argv[1]); out = sys.argv[2]
h.call("settings", {"pill_scale": 1.4, "text_scale": 1.25, "orb_scale": 1.2, "reduce_motion": False, "click_effects": False})
def shot(name, msg, wait=0.7, levels=None):
    h.call("pill", {"bubble": "", "visible": True})
    h.call("pill", msg); time.sleep(0.3)
    for lv in levels or []: h.call("pill_level", {"level": lv}); time.sleep(0.12)
    time.sleep(wait)
    r = h.call("settings", {"pill_snapshot": f"{out}/{name}.png"})
    print(name, r.get("pill_snapshot"))
#shot("1-waiting", {"state": "paused", "text": ""})
shot("2-listening", {"state": "listening", "text": "Open Safari"}, levels=[0.5, 0.8, 0.6, 0.7])
#shot("3-working", {"state": "working", "text": "Step 2: clicking Continue", "progress": 0.5})
#shot("4-asking", {"state": "confirm", "text": "Needs your OK", "actions": [{"id": "no", "title": "Cancel"}, {"id": "yes", "title": "Do it"}], "bubble": "Move \"notes.txt\" to the Trash? Say do it, or cancel.", "bubble_ms": 0})
#shot("5-done", {"state": "done", "text": "Done", "fx": "done", "bubble": "The weather in Paris: 12 degrees and cloudy.", "bubble_ms": 0}, wait=0.15)
h.call("pill", {"visible": False}); h.close()
