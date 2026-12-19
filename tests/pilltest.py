# The floating button's layout at several sizes, on a test helper's own button (placed away from the user's).
import sys, os, json, time
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
os.environ["ANTDRIVE_PILL_AT"] = "700,420"
from hdrive import H
h = H(sys.argv[1]); bad = 0
def t(name, cond, extra=""):
    global bad
    if not cond: bad += 1
    print("ok  " if cond else "FAIL", name, extra)
def frames(**k): return h.call("settings", dict(frames=True, **k), timeout=8)
out = {}
for S, T in [(1, 1), (0.75, 0.75), (2.5, 2.5), (1, 2.5), (2.5, 0.75), (1.35, 1.25)]:
    h.call("settings", {"pill_scale": S, "text_scale": T, "orb_scale": 1})
    h.call("pill", {"state": "working", "text": "Step 3: clicking the Continue button", "bubble": "This is what a reply looks like when it runs to a couple of lines of text.", "bubble_ms": 0}); time.sleep(0.5)
    w = frames()["frames"]
    h.call("pill", {"state": "confirm", "text": "move \"hello.txt\" to the Trash", "actions": [{"id": "no", "title": "Cancel"}, {"id": "yes", "title": "Do it"}]}); time.sleep(0.45)
    c = frames()["frames"]
    h.call("pill", {"state": "listening", "text": "Listening", "level": 0.6}); time.sleep(0.35)
    l = frames()["frames"]
    h.call("pill", {"state": "idle", "bubble": ""}); time.sleep(0.45)
    i = frames()["frames"]
    out[(S, T)] = (w, c, l, i)
    print(f"  {S} / {T}: working {w['panel']} orb {w['orb']} label {w['label']} bubble {w['bubble']} | confirm {c['panel']} buttons {c['buttons']} | listening wave {l['wave']} | idle {i['panel']}")
    t(f"size {S} / text {T}: everything is laid out and alive", w["visible"] and w["bubble_visible"] and w["label"][0] > 20 and len(c["buttons"]) == 2 and all(b[0] > 10 and b[1] > 10 for b in c["buttons"]) and l["wave"][0] > 5 and i["panel"][0] == i["panel"][1],)
n, sm, bg = out[(1, 1)], out[(0.75, 0.75)], out[(2.5, 2.5)]
t("normal: 36 pt glass (64 with its margin), 14 pt orb", n[3]["panel"] == [64, 64] and n[0]["orb"] == [14, 14], str(n[3]["panel"]))
t("smaller is smaller, bigger is bigger (button, orb, label, bubble, buttons, wave)",
  sm[3]["panel"][1] < n[3]["panel"][1] < bg[3]["panel"][1] and sm[0]["orb"][0] < 14 < bg[0]["orb"][0] and sm[0]["label"][1] < n[0]["label"][1] < bg[0]["label"][1]
  and sm[0]["bubble"][1] <= n[0]["bubble"][1] < bg[0]["bubble"][1] and sm[1]["buttons"][0][1] < n[1]["buttons"][0][1] < bg[1]["buttons"][0][1] and sm[2]["wave"][0] < n[2]["wave"][0] < bg[2]["wave"][0])
t("big text alone makes the button tall enough for it", out[(1, 2.5)][0]["panel"][1] - 28 >= out[(1, 2.5)][0]["label"][1])
t("the label fits inside the glass at every size", all(v[0]["label"][1] <= v[0]["panel"][1] - 28 for v in out.values()))
t("the buttons fit inside the glass at every size", all(b[1] <= v[1]["panel"][1] - 28 for v in out.values() for b in v[1]["buttons"]))
t("the button stays on the screen where it was put", all(abs(v[3]["origin"][0] + v[3]["panel"][0] - 14 - 700) < 1.5 for v in out.values()), str(bg[3]["origin"]))
h.call("pill", {"visible": False}); t("still answering at the end", h.call("ping" if False else "settings", {})["pill"]["scale"] == 1.35)
print("ALL OK" if not bad else f"{bad} FAILED"); h.close()
