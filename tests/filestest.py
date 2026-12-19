# Checks the helper's file actions inside one test folder it makes itself. Nothing outside that folder is
# read or changed: the limits are tried on names that don't exist, or with "dry": true (checks only).
import sys, os, json, time
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
from hdrive import H
SB = "~/Antdrive Self-Test"; SBX = os.path.expanduser(SB)
if os.path.exists(SBX): sys.exit("the test folder already exists; not touching it")
h = H(sys.argv[1]); OUT = sys.argv[2]
bad = 0
def f(**a): return h.act(dict(action="files", **a), settle_ms=0)["results"][0]
def ok(name, r, cond=lambda o: True):
    global bad
    good = bool(r.get("ok") and cond(r.get("output") or r))
    if not good: bad += 1
    print("ok  " if good else "FAIL", name, "->", json.dumps(r.get("output") if r.get("ok") else r.get("error"))[:140])
    return good
def no(name, r, word=""):
    global bad
    good = (not r.get("ok")) and word.lower() in (r.get("error") or "").lower()
    if not good: bad += 1
    print("ok  " if good else "FAIL", name, "-> refused:" if not r.get("ok") else "-> NOT REFUSED", (r.get("error") or json.dumps(r.get("output")))[:120])
r = f(op="mkdir", path=SB); print("result shape:", json.dumps(r)[:160])
ok("mkdir", r)
ok("write new", f(op="write", path=SB+"/notes/one.txt", text="alpha line\nbeta line\n"), lambda o: o.get("chars") == 21)
no("write again without overwrite", f(op="write", path=SB+"/notes/one.txt", text="x"), "already exists")
ok("read", f(op="read", path=SB+"/notes/one.txt"), lambda o: o["text"].startswith("alpha") and o["cut"] is False)
ok("dry overwrite changes nothing", f(op="write", path=SB+"/notes/one.txt", text="gamma", overwrite=True, dry=True), lambda o: o["would"] == "replace")
ok("  still the old text", f(op="read", path=SB+"/notes/one.txt"), lambda o: o["text"].startswith("alpha"))
ok("overwrite", f(op="write", path=SB+"/notes/one.txt", text="gamma", overwrite=True))
ok("read after overwrite", f(op="read", path=SB+"/notes/one.txt"), lambda o: o["text"] == "gamma")
ok("list", f(op="list", path=SB+"/notes"), lambda o: [i["name"] for i in o["items"]] == ["one.txt"])
ok("info", f(op="info", path=SB+"/notes"), lambda o: o["kind"] == "folder" and o["items"] == 1)
ok("copy", f(op="copy", **{"from": SB+"/notes/one.txt", "to": SB+"/notes/two.txt"}))
no("copy onto existing", f(op="copy", **{"from": SB+"/notes/one.txt", "to": SB+"/notes/two.txt"}), "already exists")
ok("dry move reports, moves nothing", f(op="move", dry=True, **{"from": [SB+"/notes/one.txt", SB+"/notes"], "to_dir": SB+"/sorted"}), lambda o: o["folders"] == 1 and len(o["items"]) == 2 and not os.path.exists(SBX+"/sorted"))
ok("move into folder", f(op="move", **{"from": [SB+"/notes/one.txt", SB+"/notes/two.txt"], "to_dir": SB+"/sorted"}), lambda o: len(o["moved"]) == 2)
ok("move = rename", f(op="move", **{"from": SB+"/sorted/two.txt", "to": SB+"/sorted/renamed.txt"}))
ok("find by name", f(op="find", name="renamed", **{"in": SB}), lambda o: o["count"] >= 1 and o["items"][0]["name"] == "renamed.txt")
dry_ok = ok("dry trash reports, trashes nothing", f(op="trash", path=SB+"/sorted/renamed.txt", dry=True), lambda o: o["would"] == "trash" and os.path.exists(SBX+"/sorted/renamed.txt"))
ok("trash", f(op="trash", path=SB+"/sorted/renamed.txt"), lambda o: len(o["trashed"]) == 1)
ok("gone after trash", f(op="list", path=SB+"/sorted"), lambda o: [i["name"] for i in o["items"]] == ["one.txt"])
# limits (names that don't exist, links made inside the test folder, or dry runs)
no("outside home", f(op="list", path=OUT), "outside")
no("outside home via ..", f(op="read", path="~/../Shared/antdrive-no-such-file.txt"), "outside")
no("Library", f(op="list", path="~/Library/antdrive-no-such-folder"), "off limits")
no("a dot folder of home", f(op="list", path="~/.antdrive-no-such-folder"), "off limits")
no("a dot file: write", f(op="write", path=SB+"/.hidden", text="x"), "hidden")
os.symlink(OUT, SBX+"/escape")
no("a link that leads outside", f(op="list", path=SB+"/escape"), "outside")
no("write through the link", f(op="write", path=SB+"/escape/antdrive-x.txt", text="x"), "outside")
os.makedirs(SBX+"/.hid"); os.symlink(SBX+"/.hid", SBX+"/hidlink")
no("a link into a dot folder", f(op="list", path=SB+"/hidlink"), "hidden")
open(SBX+"/sorted/my passwords.txt", "w").write("not real")
no("a name that says secret: read", f(op="read", path=SB+"/sorted/my passwords.txt"), "password")
ok("  and find leaves it out", f(op="find", name="passwords", **{"in": SB}), lambda o: o["count"] == 0)
no("  copy it under another name", f(op="copy", **{"from": SB+"/sorted/my passwords.txt", "to": SB+"/sorted/p.txt"}), "keys or passwords")
no("  rename it", f(op="move", **{"from": SB+"/sorted/my passwords.txt", "to": SB+"/sorted/p.txt"}), "keys or passwords")
os.makedirs(SBX+"/passwords"); open(SBX+"/passwords/bank.txt", "w").write("not real")
no("a file in a folder whose name says secret: read", f(op="read", path=SB+"/passwords/bank.txt"), "password")
no("  move it out", f(op="move", **{"from": SB+"/passwords/bank.txt", "to_dir": SB+"/sorted"}), "keys or passwords")
no("  rename the folder", f(op="move", **{"from": SB+"/passwords", "to": SB+"/pw"}), "keys or passwords")
open(SBX+"/server.key", "w").write("-----BEGIN PRIVATE KEY-----")
no("a small .key file: read", f(op="read", path=SB+"/server.key"), "password")
open(SBX+"/talk.key", "wb").write(b"PK" + b"0" * 40000)
ok("a big .key file (a presentation) can be moved", f(op="move", **{"from": SB+"/talk.key", "to_dir": SB+"/sorted"}))
ok("a file about 'disaster recovery' is ordinary", f(op="write", path=SB+"/disaster recovery plan.txt", text="x"))
no("write a .command", f(op="write", path=SB+"/run.command", text="echo hi"), "run or follow")
no("write a .webloc", f(op="write", path=SB+"/x.webloc", text="x"), "run or follow")
no("rename to .command", f(op="move", **{"from": SB+"/sorted/one.txt", "to": SB+"/sorted/one.command"}), "run or follow")
open(SBX+"/page.html", "w").write("<html></html>")
no("open a web page file", f(op="open", path=SB+"/page.html"), "only open")
os.makedirs(SBX+"/Fake.app/Contents")
no("open an app bundle", f(op="open", path=SB+"/Fake.app"), "only open")
open(SBX+"/noext", "w").write("#!/bin/sh\n"); os.chmod(SBX+"/noext", 0o755)
no("open a program file", f(op="open", path=SB+"/noext"), "only open")
if dry_ok:  # only once a dry run is known to change nothing
    no("trash a home folder (dry)", f(op="trash", path="~/Documents", dry=True), "own folders")
    no("move a home folder (dry)", f(op="move", dry=True, **{"from": "~/Documents", "to": SB+"/Docs"}), "own folders")
    no("trash home itself (dry)", f(op="trash", path="~", dry=True), "own folders")
no("folder into itself", f(op="move", **{"from": SB+"/sorted", "to": SB+"/sorted/inner"}), "inside itself")
no("unknown op", f(op="delete", path=SB+"/sorted/one.txt"), "unknown op")
no("missing path", f(op="read"), "missing")
open(SBX+"/r.rtf", "w").write(r"{\rtf1\ansi Hello {\b rich} text.}")
t0 = time.time(); ok("rtf read", f(op="read", path=SB+"/r.rtf"), lambda o: "Hello rich text." in o["text"]); print("  took %.0f ms" % ((time.time() - t0) * 1000))
# sizes
s = h.call("settings", {})["pill"]; print("sizes normal:", json.dumps(s))
b = h.call("settings", {"text_scale": 1.5})["pill"]; print("text 1.5:   ", json.dumps(b))
c = h.call("settings", {"pill_scale": 2, "orb_scale": 1.5})["pill"]; print("pill 2:     ", json.dumps(c))
d = h.call("settings", {"pill_scale": 9, "text_scale": 0.1})["pill"]; print("clamped:    ", json.dumps(d))
e = h.call("settings", {"pill_scale": 1, "text_scale": 1, "orb_scale": 1})["pill"]
g = h.call("settings", {"pill_large": True})["pill"]; print("old switch: ", json.dumps(g))
for name, cond in [("bigger text -> bigger fonts", b["label_font"] > s["label_font"] and b["bubble_font"] > s["bubble_font"] and b["button_font"] > s["button_font"]),
                   ("bigger pill -> taller, bigger orb", c["height"] > b["height"] and c["orb"] > b["orb"]),
                   ("clamped to the range", d["scale"] == 2.5 and d["text_scale"] == 0.75),
                   ("back to normal", e == s), ("normal is 36 / 14 / 13", s["height"] == 36 and s["orb"] == 14 and s["label_font"] == 13),
                   ("old on/off switch still works", g["height"] == 49 and g["label_font"] > 13)]:
    if not cond: bad += 1
    print("ok  " if cond else "FAIL", name)
for p in ["escape", "hidlink"]: os.unlink(SBX+"/"+p)
ok("the test folder goes to the Trash", f(op="trash", path=SB))
print("ALL OK" if not bad else f"{bad} FAILED"); h.close()
