# The helper's index of installed apps (apps_index) is quick and launches nothing: it reads Info.plist files
# only. The apps running before and after are compared (the helper's own list and every process started
# from an app bundle), and the timings checked. Prints counts and times only, never an app's name.
#   python3 tests/apps_index_probe.py <path to antdrive-helper>
import json, os, subprocess, sys, tempfile, time
HELPER = sys.argv[1]
SB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nokeychain.sb")
root = tempfile.mkdtemp(prefix="tact-apps-")
env = dict(os.environ, ANTDRIVE_ROOT=root, ANTDRIVE_NO_REFOCUS="1")

def app_procs():
    out = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True).stdout
    return {l.split(None, 1)[0] for l in out.splitlines() if ".app/Contents/MacOS/" in l and "antdrive-helper" not in l}

before = app_procs()
p = subprocess.Popen(["sandbox-exec", "-f", SB, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, env=env)
got = {}
def call(i, cmd, args=None):
    t0 = time.time()
    p.stdin.write(json.dumps({"id": i, "cmd": cmd, "args": args or {}}) + "\n"); p.stdin.flush()
    while True:
        line = p.stdout.readline()
        if not line: return None, 0
        try: o = json.loads(line)
        except ValueError: continue
        if o.get("id") == i: return o.get("result", {}), (time.time() - t0) * 1000

hello, _ = call(1, "hello")
run1, _ = call(2, "apps_running")
idx1, wall1 = call(3, "apps_index")
idx2, wall2 = call(4, "apps_index")
# "open with" a named app: the refusals, as dry runs on the home folder itself (nothing is ever opened here).
def open_with(i, app):
    r, _ = call(i, "act", {"actions": [{"action": "files", "op": "open", "path": "~", "with": app, "dry": True}], "settle_ms": 0})
    return ((r or {}).get("results") or [{}])[0]
ow = {app: open_with(10 + i, app) for i, app in enumerate(["Terminal", "Preview", "Keychain Access", "No Such App Zq"])}
run2, _ = call(5, "apps_running")
p.stdin.close(); p.wait(timeout=10)
after = app_procs()

bad = 0
def t(name, ok, extra=""):
    global bad
    print("ok  " if ok else "FAIL", name, f"| {extra}" if extra else ""); bad += not ok
apps = (idx1 or {}).get("apps", [])
t("hello reports whether the on-device model is there (true or false)", isinstance((hello or {}).get("on_device_model"), bool), f"on_device_model={(hello or {}).get('on_device_model')}")
t("apps_index lists installed apps", len(apps) > 5, f"{len(apps)} apps")
need = {"name", "bundle_id", "version", "path", "categories", "types", "owns", "schemes", "scriptable"}
t("  each with name, bundle id, version, path, categories, document types, URL schemes and scriptable", all(need <= set(a) for a in apps), "")
t("  some open documents, some take links, some can be scripted", any(a["types"] for a in apps) and any(a["schemes"] for a in apps) and any(a["scriptable"] for a in apps), "")
t("  no password manager or sign-in prompt is listed", not any(str(a.get("bundle_id", "")).lower() in ("com.apple.keychainaccess", "com.apple.passwords", "com.1password.1password", "com.bitwarden.desktop") for a in apps), "")
t("the first read is quick (under 300 ms in the helper)", (idx1 or {}).get("ms", 9999) < 300, f"{(idx1 or {}).get('ms')} ms in the helper, {wall1:.0f} ms round trip")
t("the second comes from memory (folders unchanged) and is quicker still", (idx2 or {}).get("cached") is True and (idx2 or {}).get("ms", 9999) <= max(5, (idx1 or {}).get("ms", 0)), f"{(idx2 or {}).get('ms')} ms, {wall2:.0f} ms round trip")
t("open with a terminal is refused (it runs what it opens)", "runs what it opens" in str(ow["Terminal"].get("error")), ow["Terminal"].get("error"))
t("open with an app that doesn't list the file's type is refused", "doesn't list" in str(ow["Preview"].get("error")), ow["Preview"].get("error"))
t("open with a password manager or an app that isn't there is refused", "never looks at" in str(ow["Keychain Access"].get("error")) and "no app called" in str(ow["No Such App Zq"].get("error")), (ow["Keychain Access"].get("error"), ow["No Such App Zq"].get("error")))
pids = lambda r: {a["pid"] for a in (r or {}).get("apps", [])}
t("it launched nothing: the running apps are the same before and after", pids(run1) == pids(run2), f"{len(pids(run1))} before, {len(pids(run2))} after")
t("  and no process from an app bundle started meanwhile", not (after - before), f"{len(after - before)} new")
t("apps_running never lists Tact, Claude or the helper itself", not any(str(a.get("bundle_id", "")).startswith(("dev.antdrive", "com.anthropic")) for a in (run1 or {}).get("apps", [])), "")
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
