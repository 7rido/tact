"""File access through the real page: Tact.exe's shell (built for the Mac) hidden, with the stand-in
helper (whose files are the real files.rs, in a stand-in home and Recycle Bin) and the stand-in Claude
API. Three tasks: write a file, read it back, move it to the Trash. The page asks before the Trash
(the test answers Cancel by itself), so the file must still be there. Nothing touches the real home.
Usage: run_files_mac.py <scratch dir>"""
import glob, json, os, shutil, subprocess, sys, time
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORK = sys.argv[1]; PORT = 47994
shutil.rmtree(WORK, ignore_errors=True); HOME = WORK + "/home"; os.makedirs(HOME + "/.antdrive"); os.makedirs(WORK + "/helper")
os.makedirs(HOME + "/Documents"); os.makedirs(HOME + "/AppData/Roaming")
shutil.copy(ROOT + "/target/debug/Tact", WORK); shutil.copy(ROOT + "/target/debug/antdrive-helper", WORK + "/helper")
shutil.copytree(ROOT + "/dist/Tact-Windows/page", WORK + "/page")
json.dump({"model": "ext:anthropic:claude-opus-5-5", "speak": False, "sounds": False, "quickStart": True, "extTrust": True, "files": True}, open(HOME + "/.antdrive/prefs.json", "w"))
json.dump([{"id": "anthropic", "name": "Claude", "kind": "anthropic", "base": f"http://127.0.0.1:{PORT}/v1",
            "models": [{"id": "claude-opus-5-5", "label": "Claude Opus 5.5", "images": True}]}], open(HOME + "/.antdrive/providers.json", "w"))
REQ = WORK + "/requests.jsonl"
mock = subprocess.Popen([sys.executable, "-I", ROOT + "/tests/mockclaude.py", str(PORT), REQ]); time.sleep(0.6)
tasks = ['In the folder ~/Antdrive Self-Test create a text file called hello.txt that says "blue heron"',
         "What does the file ~/Antdrive Self-Test/hello.txt say?", "Move hello.txt in the test folder to the Trash"]
env = dict(os.environ, TACT_HOME=HOME, TACT_HIDDEN="1", TACT_TASK="\n".join(tasks), ANTDRIVE_TEST_KEY="test-key", ANTDRIVE_NO_REFOCUS="1",
           TACT_TEST_HOME=HOME, TACT_TEST_TRASH=WORK + "/bin")
app = subprocess.Popen([WORK + "/Tact"], env=env, cwd=WORK, stdout=subprocess.DEVNULL, stderr=open(WORK + "/shell.log", "w"))
def rows():
    out = []
    for f in glob.glob(HOME + "/Library/Logs/Antdrive/actions-*.jsonl"):
        for l in open(f):
            try: out.append(json.loads(l))
            except Exception: pass
    return out
t0 = time.time()
while time.time() - t0 < 60:
    if len({r["task"].split("\n")[0] for r in rows() if "task" in r and "stats" in r} & set(tasks)) == len(tasks) or app.poll() is not None: break
    time.sleep(0.5)
time.sleep(1); app.terminate(); mock.terminate()
R = rows(); bad = 0
def t(name, ok, extra=""):
    global bad; bad += 0 if ok else 1; print("ok  " if ok else "FAIL", name, ("| " + str(extra)[:220]) if extra != "" else "")
say = lambda i: next((r.get("say", "") for r in R if "task" in r and "stats" in r and r["task"].split("\n")[0] == tasks[i]), "(did not finish)")
acts = [r for r in R if "action" in r and r["action"].get("action") == "files"]
f = HOME + "/Antdrive Self-Test/hello.txt"
t("write: the file is there with its words", os.path.exists(f) and open(f).read() == "blue heron", say(0))
# The page keeps neither file contents nor answers made from them, only sizes: 10 characters is "blue heron".
reads = [a["result"] for a in acts if a["action"].get("op") == "read"]
t("read: the words came back (10 characters) and the task answered", any(r.get("ok") and r.get("chars") == 10 for r in reads) and say(1) != "(did not finish)", (reads, say(1)))
asked = [r["selftest_asked"] for r in R if "selftest_asked" in r] + [r.get("confirm") for r in R if r.get("confirm")]
t("trash: the page asked first, worded from the dry run, in Windows words", any('"hello.txt" to the Recycle Bin' in (a or "") for a in asked), asked)
t("trash: answered Cancel, so the file is still there and the bin is empty", os.path.exists(f) and not os.listdir(WORK + "/bin") if os.path.exists(WORK + "/bin") else os.path.exists(f), say(2))
t("paths came back the Mac's way: the question's name was cut from \"~/Antdrive Self-Test/hello.txt\" at its last /", any(a == 'move "hello.txt" to the Recycle Bin' for a in asked), asked)
ui = [r["ui"] for r in R if "ui" in r]
t("no page errors", not [u for u in ui if u.startswith("error") or "Error" in u], [u for u in ui if "rror" in u][:3])
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
