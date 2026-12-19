import sys, os, json, time, subprocess, math
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
os.environ["ANTDRIVE_PILL_AT"] = "1200,300"
from hdrive import H
h = H(sys.argv[1]); out = sys.argv[2]; os.makedirs(out, exist_ok=True)
h.call("settings", {"pill_scale": 1.4, "text_scale": 1.25, "orb_scale": 1.2, "reduce_motion": False, "click_effects": False})
frames = {}
def snap(seq, n, ms):
    p = f"{out}/{seq}-{n:03d}.png"; h.call("settings", {"pill_snapshot": p}); frames.setdefault(seq, []).append(f"{p}:{ms}")
def pill(msg, settle=0.12): h.call("pill", msg); time.sleep(settle)
# 1. a task, start to finish
s = "task"; n = 0
pill({"visible": True, "bubble": ""}); pill({"state": "paused", "text": ""}, 0.4)
for _ in range(1): snap(s, n, 900); n += 1
pill({"state": "listening", "text": "Listening…"}, 0.3)
words = ["Listening…", "Open", "Open Safari", "Open Safari and look", "Open Safari and look up", "Open Safari and look up the weather"]
for i, wds in enumerate(words):
    pill({"text": wds}, 0.05)
    for k in range(3):
        h.call("pill_level", {"level": 0.35 + 0.5 * abs(math.sin(i * 1.7 + k))}); time.sleep(0.09)
        snap(s, n, 110); n += 1
pill({"state": "working", "text": "Planning…", "progress": None}, 0.3); snap(s, n, 700); n += 1
for p, txt in [(0.0, "Step 1: opening Safari"), (0.34, "Step 2: typing \u201cweather\u201d"), (0.67, "Step 3: pressing Return"), (1.0, "Reading the result")]:
    pill({"text": txt, "progress": p}, 0.3); snap(s, n, 650); n += 1
pill({"state": "done", "text": "Done", "fx": "done", "bubble": "It's 12 degrees and cloudy in Paris.", "bubble_ms": 0}, 0.15); snap(s, n, 1800); n += 1
pill({"state": "paused", "text": "", "bubble": ""}, 0.4); snap(s, n, 900); n += 1
# 2. asking for your OK, answered by voice
s = "ask"; n = 0
pill({"state": "working", "text": "Step 2: moving notes.txt", "progress": 0.5, "bubble": ""}, 0.3); snap(s, n, 800); n += 1
pill({"state": "confirm", "text": "Needs your OK", "actions": [{"id": "no", "title": "Cancel"}, {"id": "yes", "title": "Do it"}], "bubble": "Move \u201cnotes.txt\u201d to the Trash? Say do it, or cancel.", "bubble_ms": 0}, 0.3); snap(s, n, 1800); n += 1
pill({"state": "listening", "text": "\u201cDo it.\u201d", "bubble": ""}, 0.1)
for k in range(4): h.call("pill_level", {"level": [0.6, 0.9, 0.5, 0.2][k]}); time.sleep(0.09); snap(s, n, 120); n += 1
pill({"state": "working", "text": "Moving it to the Trash", "progress": 1.0}, 0.3); snap(s, n, 700); n += 1
pill({"state": "done", "text": "Done", "fx": "done", "bubble": "notes.txt is in the Trash.", "bubble_ms": 0}, 0.15); snap(s, n, 1800); n += 1
pill({"visible": False}); h.close()
json.dump(frames, open(f"{out}/frames.json", "w"))
