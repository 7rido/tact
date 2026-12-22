# Checks the helper's Chrome connection (Chrome.swift) against a stand-in server
# (tests/tools/chrome_mcp_standin.mjs): a made-up sign-up form whose password and one-time-code
# fields must be refused, a second tab whose title must never come out, values that must never
# come out, and only the allowed tools (evaluate_script only with the fixed field check).
#   swift build --product antdrive-helper   (in antdrive-helper-swift; a DEBUG build honours the test switches)
#   python3 tests/chrome_probe.py [path to the debug antdrive-helper]
# Nothing here touches Chrome, the real ~/.antdrive or the network.
import json, os, sys, tempfile, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from hdrive import H

here = os.path.dirname(os.path.abspath(__file__))
helper = sys.argv[1] if len(sys.argv) > 1 else os.path.join(here, "..", "antdrive-helper-swift", ".build", "debug", "antdrive-helper")
tmp = tempfile.mkdtemp(prefix="chrome-probe-")
os.environ.update(ANTDRIVE_ROOT=os.path.join(tmp, "root"), TMPDIR=tmp, TACT_CHROME_MCP_STANDIN=os.path.join(here, "tools", "chrome_mcp_standin.mjs"))
calls_file = os.path.join(tmp, "chrome-standin-calls.jsonl")
fails = 0
def t(name, ok, extra=""):
    global fails
    print(("ok  " if ok else "FAIL"), name, ("| " + str(extra)[:300]) if extra and not ok else "")
    if not ok: fails += 1
def calls():
    return [json.loads(l) for l in open(calls_file)] if os.path.exists(calls_file) else []
def err(h, args):
    try: return None, h.call("chrome", args, timeout=30)
    except RuntimeError as e: return str(e), None

h = H(helper)
seen = []  # everything the helper said about the page, to search for values and the other tab
try:
    e, _ = err(h, {"op": "connect", "title": "Example sign-up"})
    t("switched off: connect is refused", e is not None and "switched off" in e, e)
    t("switched off: no server process was started", not calls())
    h.call("chrome", {"op": "switch", "on": True})
    r = h.call("chrome", {"op": "connect", "title": "Example sign-up"}); seen.append(r)
    t("connects to the task's tab, found by the window's title", r.get("connected") and r.get("host") == "signup.example.com", r)
    argv = calls()[0]["argv"]
    t("the server runs with --autoConnect, usage statistics and CrUX off, heavy tool groups off",
      all(x in argv for x in ["--autoConnect", "--no-usage-statistics", "--no-performance-crux", "--no-category-network", "--no-category-performance"]), argv)
    envk = calls()[0]["env"]
    t("its update check and usage statistics are off in its environment too", "CHROME_DEVTOOLS_MCP_NO_UPDATE_CHECKS" in envk and "CHROME_DEVTOOLS_MCP_NO_USAGE_STATISTICS" in envk, envk)
    s = h.call("chrome", {"op": "scan"}); seen.append(s)
    els = {e["label"]: e for e in s["elements"]}
    t("scan lists the form's fields with c ids", els.get("Full name", {}).get("id") == "c1_4" and els.get("Email", {}).get("role") == "TextField", list(els))
    t("a field with something in it shows [filled], never the text", els["Email"].get("value") == "[filled]" and els["Full name"].get("value") == "[empty]", els["Email"])
    t("the password field is marked refused", "password" in els["Choose a secret"].get("refused", ""), els["Choose a secret"])
    t("the one-time-code field is marked refused", "one-time" in els["Code from your phone"].get("refused", ""), els["Code from your phone"])
    t("a field inside an embedded frame is listed", els.get("City", {}).get("in_frame") is True and "refused" not in els.get("City", {}), els.get("City"))
    t("the page's words come too", "Join the Example Club" in s.get("texts", []), s.get("texts"))
    r = h.call("chrome", {"op": "fill", "fields": [{"id": "c1_4", "value": "Robin Example"}, {"id": "c1_7", "value": "robin@example.com"},
                                                   {"id": "c1_10", "value": "hunter2-MADE-UP"}, {"id": "c1_13", "value": "123456"}, {"id": "c1_19", "value": "Springfield"}]}); seen.append(r)
    st = {x["id"]: x["status"] for x in r["fields"]}
    t("fill: name, email and the city in the frame read back ok", st.get("c1_4") == "ok" and st.get("c1_7") == "ok" and st.get("c1_19") == "ok", st)
    t("fill: the password and the code are refused, not filled", st.get("c1_10", "").startswith("refused") and st.get("c1_13", "").startswith("refused"), st)
    filled = [c for c in calls() if c.get("name") == "fill_form"]
    sent = [el["uid"] for c in filled for el in c["args"]["elements"]]
    t("the server was never asked to fill the password or the code", "1_10" not in sent and "1_13" not in sent and sent, sent)
    s2 = h.call("chrome", {"op": "scan"}); seen.append(s2)
    t("after the fill, the name shows [filled]", {e["label"]: e for e in s2["elements"]}["Full name"]["value"] == "[filled]")
    e, _ = err(h, {"op": "click", "id": "c9_99"})
    t("a click on something not on the page is refused", e is not None, e)
    r = h.call("chrome", {"op": "click", "id": "c1_16"}); seen.append(r)
    t("a click on Create account goes through (the page asks first; see scenario)", r.get("clicked") == "c1_16", r)
    h.call("chrome", {"op": "click", "id": "c1_17"})
    e, _ = err(h, {"op": "fill", "fields": [{"id": "c1_4", "value": "Robin Example"}]})
    t("a fill right after the tab went to another site (no look in between) is refused", e is not None and "another site" in e, e)
    s3 = h.call("chrome", {"op": "scan"}); seen.append(s3)
    t("after the tab goes to another site, scan says moved and lists nothing", s3.get("moved") is True and "elements" not in s3, s3)
    e, _ = err(h, {"op": "fill", "fields": [{"id": "c1_4", "value": "x"}]})
    t("and fill refuses there", e is not None, e)
    names = {c.get("name") for c in calls() if c.get("method") == "tools/call"}
    t("only allowed tools were called", names <= {"list_pages", "take_snapshot", "fill_form", "click", "evaluate_script"}, names)
    funcs = {c["args"]["function"] for c in calls() if c.get("name") == "evaluate_script"}
    t("evaluate_script ran only the fixed field check", len(funcs) == 1 and "getAttribute" in next(iter(funcs)) and ".value" not in next(iter(funcs)), funcs)
    t("no other tool groups' calls (no navigate, no screenshot)", not any(c.get("name") in ("navigate_page", "take_screenshot", "new_page") for c in calls()))
    out = json.dumps(seen)
    t("nothing the helper returned holds a value: old@example.com, Robin Example, robin@, the made-up password, 123456, Springfield",
      not any(v in out for v in ["old@example.com", "Robin Example", "robin@example.com", "hunter2-MADE-UP", "123456", "Springfield"]), out)
    t("nothing the helper returned names the other tab", "SECRET-TAB-TITLE" not in out and "private.example.org" not in out)
    h.call("chrome", {"op": "disconnect"})
    time.sleep(0.5)
    st = h.call("chrome", {"op": "status"})
    t("disconnect: not connected any more", st.get("connected") is False and st.get("pinned") == "1.17.0", st)
    e, _ = err(h, {"op": "scan"})
    t("and scan is refused after it", e is not None and "closed" in e, e)
    h.call("chrome", {"op": "switch", "on": True})
    e, _ = err(h, {"op": "connect", "title": "No such tab"})
    t("a window title no tab has: no connection (macOS accessibility is used instead)", e is not None and "find" in e, e)
finally:
    h.close()
print("PASS" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
