# Runs Tact.app on this Mac without touching the owner's Tact: a stand-in home folder for its
# settings and logs, no window, no shortcuts, no menu bar item, no sound, a stand-in for Claude's
# API on localhost, and tasks made only of size and file steps (nothing moves the pointer).
import json, os, re, subprocess, sys, time, glob, shutil
APP, WORK = sys.argv[1], sys.argv[2]
PORT = 47991
# A second install (build-app.sh with TACT_PROFILE) keeps its things in the folders its Info.plist names.
import plistlib; INFO = plistlib.load(open(APP + "/Contents/Info.plist", "rb"))
# macOS ends the helper the moment it opens the microphone when the app has no reason to show (22 Dec 2026).
MISSING = [k for k in ("NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription") if not INFO.get(k)]
if MISSING: sys.exit(f"FAIL the app's Info.plist lacks {MISSING}: voice would crash the helper")
DATA, LOGS, BUNDLE = INFO.get("TactDataFolder", ".antdrive"), INFO.get("TactLogsFolder", "Antdrive"), os.path.basename(APP.rstrip("/"))
HOME = WORK + "/home"; shutil.rmtree(WORK, ignore_errors=True); os.makedirs(HOME + "/" + DATA)
REQ = WORK + "/requests.jsonl"
SBX = os.path.expanduser("~/Antdrive Self-Test")
HELPER_VERSION = re.search(r'helperVersion = "([^"]+)"', open(os.path.dirname(os.path.abspath(__file__)) + "/../antdrive-helper-swift/Sources/AntdriveHelper/Protocol.swift").read()).group(1)
if os.path.exists(SBX): sys.exit("the test folder already exists; not touching it")
json.dump({"model": "ext:anthropic:claude-opus-5-5", "files": True, "speak": False, "sounds": False, "quickStart": True, "extTrust": True}, open(HOME + "/" + DATA + "/prefs.json", "w"))
json.dump([{"id": "anthropic", "name": "Claude", "kind": "anthropic", "base": f"http://127.0.0.1:{PORT}/v1",
            "models": [{"id": "claude-opus-5-5", "label": "Claude Opus 5.5", "images": True}, {"id": "claude-haiku-5-5", "label": "Claude Haiku 5.5", "images": True}]}], open(HOME + "/" + DATA + "/providers.json", "w"))
mock = subprocess.Popen([sys.executable, "-I", os.path.dirname(os.path.abspath(__file__)) + "/mockclaude.py", str(PORT), REQ])
time.sleep(0.6)
tasks = ["Can you make your text bigger?", "I can hardly make out what you write to me.",
         "Make a file called hello.txt that says blue heron in the test folder", "What does the file hello.txt in the test folder say?",
         "Move hello.txt in the test folder to the Trash"]
env = dict(os.environ, TACT_HOME=HOME, TACT_HIDDEN="1", TACT_TASK="\n".join(tasks), ANTDRIVE_TEST_KEY="test-key", ANTDRIVE_PILL_AT="700,420")
app = subprocess.Popen([APP + "/Contents/MacOS/tact"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
def rows():
    out = []
    for f in glob.glob(HOME + "/Library/Logs/" + LOGS + "/actions-*.jsonl"):
        for l in open(f):
            try: out.append(json.loads(l))
            except Exception: pass
    return out
t0 = time.time(); done = []
while time.time() - t0 < 75:
    done = [r for r in rows() if "task" in r and "stats" in r]
    if len(done) >= len(tasks) or app.poll() is not None: break
    time.sleep(0.5)
time.sleep(1.0)
R = rows(); reqs = [json.loads(l) for l in open(REQ)] if os.path.exists(REQ) else []
bad = 0
def t(name, ok, extra=""):
    global bad
    if not ok: bad += 1
    print("ok  " if ok else "FAIL", name, ("| " + str(extra)) if extra != "" else "")
ui = [r["ui"] for r in R if "ui" in r]
t("the app started its bundled helper and stayed up", app.poll() is None and any("helper swift v" + HELPER_VERSION in u for u in ui), next((u for u in ui if "helper swift" in u), ui[:3]))
helper_line = next((u for u in ui if u.startswith("starting helper")), "")
kids = subprocess.run(["pgrep", "-fl", BUNDLE + "/Contents/Helpers"], capture_output=True, text=True).stdout
t("  the helper is the one inside Tact.app", BUNDLE + "/Contents/Helpers/Tact Helper.app" in kids, kids.strip().split("\n")[0][:110])
by = {r["task"].split("\n")[0]: r for r in done}
def say(i): return by.get(tasks[i], {}).get("say", "(did not finish)")
def stats(i): return by.get(tasks[i], {}).get("stats", "")
prefs = json.load(open(HOME + "/" + DATA + "/prefs.json"))
t("task 1, a size request: done with no model call", "130%" in say(0) and not any(q.get("task", "").startswith("Can you make your text") for q in reqs), say(0))
t("task 2, loose words: the stand-in model resized the text", prefs.get("textScale", 1) > 1.3 and "my text is now" in say(1).lower(), f"{say(1)} | text {prefs.get('textScale')}")
t("task 3, a file made through the helper", os.path.exists(SBX + "/hello.txt") and open(SBX + "/hello.txt").read() == "blue heron", say(2))
t("task 4, the file read and answered from", say(3) == "(an answer from your files: not kept)" and "2 plan" in stats(3), stats(3)[:70])
asked = [r["selftest_asked"] for r in R if "selftest_asked" in r]
t("task 5, the Trash: it asks, the test answers Cancel, the file stays", os.path.exists(SBX + "/hello.txt") and any("Trash" in a for a in asked) and not any(r.get("approved") for r in R if "confirm" in r), asked)
t("every call to the stand-in API was well formed", reqs and all(not q.get("problems") for q in reqs), f"{len(reqs)} calls; problems: {[q['problems'] for q in reqs if q.get('problems')]}")
models = [(q.get("model"), q.get("effort")) for q in reqs if q.get("path") == "/v1/messages"]
t("plans by the picked model, short yes/no checks by the fast one at low effort", ("claude-opus-5-5", None) in models, sorted(set(map(str, models))))
OWNER = os.path.expanduser("~/.antdrive/prefs.json")  # a fresh machine has none, which is fine
t("nothing reached the owner's own settings", not os.path.exists(OWNER) or ("test-key" not in open(OWNER).read() and json.load(open(OWNER)).get("model") != "ext:anthropic:claude-opus-5-5"))
err = [u for u in ui if u.startswith("error") or "Error" in u]
t("no page errors", not err, err[:3])
app.terminate()
try: app.wait(5)
except Exception: app.kill()
time.sleep(0.8)
left = subprocess.run(["pgrep", "-fl", BUNDLE + "/Contents/Helpers"], capture_output=True, text=True).stdout.strip()
t("quitting the app ends its helper", not left, left[:100])
mock.terminate()
# the test's own folder goes to the Trash, through the helper inside the Tact.app under test
sys.path.insert(0, os.path.expanduser("~/AntdriveTests/tools"))
from hdrive import H
h = H((glob.glob(APP + "/Contents/Helpers/Tact Helper.app/Contents/MacOS/*") or [None])[0]); r = h.act({"action": "files", "op": "trash", "path": "~/Antdrive Self-Test"}, settle_ms=0)["results"][0]; h.close()
t("the test folder went to the Trash", r.get("ok") and not os.path.exists(SBX))
print("ALL OK" if not bad else f"{bad} FAILED"); print("stderr:", (app.stderr.read() or "")[-400:])
sys.exit(1 if bad else 0)  # a failed check fails the CI step
