# A helper in a stand-in home (ANTDRIVE_ROOT, as every test copy of Tact runs) keeps keys in memory and
# never touches this Mac's login Keychain. Run under tests/nokeychain.sb, so even a mistake here can't
# reach the real Keychain.  python3 tests/keys_standin.py <path to antdrive-helper>
import json, os, subprocess, sys, tempfile
HELPER = sys.argv[1]
SB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nokeychain.sb")
root = tempfile.mkdtemp(prefix="tact-keys-")
cmds = [{"id": 1, "cmd": "key_status", "args": {"items": [{"provider": "deepseek", "base_url": "https://api.example.invalid/v1"}]}},
        {"id": 2, "cmd": "key_selftest", "args": {"mode": "write"}},
        {"id": 3, "cmd": "key_selftest", "args": {"mode": "read"}},
        {"id": 4, "cmd": "key_selftest", "args": {"mode": "delete"}},
        {"id": 5, "cmd": "key_selftest", "args": {"mode": "read"}}]
env = dict(os.environ, ANTDRIVE_ROOT=root, ANTDRIVE_NO_REFOCUS="1")
p = subprocess.run(["sandbox-exec", "-f", SB, HELPER], input="\n".join(json.dumps(c) for c in cmds) + "\n",
                   capture_output=True, text=True, env=env, timeout=30)
got = {}
for l in p.stdout.splitlines():
    try: o = json.loads(l)
    except ValueError: continue
    if "id" in o: got[o["id"]] = o.get("result", {})
bad = 0
def t(name, ok, extra=""):
    global bad
    print("ok  " if ok else "FAIL", name, f"| {extra}" if extra else ""); bad += not ok
t("a stand-in home uses the in-memory store, not the Keychain", got.get(1, {}).get("store") == "memory", got.get(1))
t("  and finds no keys there", got.get(1, {}).get("has") == {"deepseek": False}, got.get(1))
t("  a made-up key is saved and read back in memory", got.get(2, {}).get("write") is True and got.get(3, {}).get("read") is True, (got.get(2), got.get(3)))
t("  and removed", got.get(4, {}).get("delete") is True and got.get(5, {}).get("read") is False, (got.get(4), got.get(5)))
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
