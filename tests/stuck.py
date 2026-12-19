import sys, os, json, time, subprocess
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
os.environ["ANTDRIVE_PILL_AT"] = "700,420"
from hdrive import H
h = H(); pid = h.p.pid
def texts():
    # the helper re-execs itself: find the child that owns windows
    out = []
    for p in subprocess.run(["pgrep", "-f", "antdrive-helper"], capture_output=True, text=True).stdout.split():
        if p in mine: 
            r = subprocess.run([os.path.expanduser("~/AntdriveTests/tools/axfind"), p, "AXStaticText"], capture_output=True, text=True).stdout
            out += [l[:110] for l in r.splitlines()]
    return out
before = set(subprocess.run(["pgrep", "-f", "antdrive-helper"], capture_output=True, text=True).stdout.split())
print("hello", h.call("hello")["version"])
mine = set(subprocess.run(["pgrep", "-f", "antdrive-helper"], capture_output=True, text=True).stdout.split())
theirs = set(sys.argv[1:]); mine -= theirs
h.call("settings", {"pill_scale": 1.35, "text_scale": 1.57, "orb_scale": 1})
seq = [{"state": "heard", "text": "FIRST PROMPT open wikipedia"}, {"state": "working", "text": "SECOND planning"}, {"state": "working", "text": "THIRD step 1: click"},
       {"state": "done", "text": "FOURTH done", "bubble": "BUBBLE-ONE reply text", "bubble_ms": 0}, {"state": "idle"}, {"state": "listening", "text": "Listening"},
       {"state": "heard", "text": "FIFTH second prompt"}, {"state": "working", "text": "SIXTH", "bubble": "BUBBLE-TWO another reply"}]
for msg in seq:
    h.call("pill", msg); time.sleep(0.5)
    f = h.call("settings", {"frames": True})["frames"]
    print(json.dumps(msg)[:70].ljust(72), "| panel", f["panel"], "label", f["label"], "bubble", f["bubble"], "|", " / ".join(texts()))
h.call("pill", {"visible": False}); h.close()
