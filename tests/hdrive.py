# Talks to an Antdrive helper in JSON lines, for tests. H(path).call(cmd, args) -> result dict.
import json, os, subprocess, threading, time
INSTALLED = os.path.expanduser("~/.antdrive/bin/antdrive-helper")
class H:
    def __init__(self, path=None):
        self.p = subprocess.Popen([path or INSTALLED], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                                  text=True, bufsize=1, env=dict(os.environ, ANTDRIVE_NO_REFOCUS="1"))
        self.res = {}; self.events = []; self.n = 0
        threading.Thread(target=self._rd, daemon=True).start()
    def _rd(self):
        for l in self.p.stdout:
            try: o = json.loads(l)
            except Exception: continue
            if "id" in o: self.res[o["id"]] = o
            else: self.events.append(o)
    def call(self, cmd, args=None, timeout=30):
        self.n += 1; i = self.n; o = {"id": i, "cmd": cmd}
        if args is not None: o["args"] = args
        self.p.stdin.write(json.dumps(o) + "\n"); self.p.stdin.flush()
        t0 = time.time()
        while i not in self.res:
            if time.time() - t0 > timeout: raise TimeoutError(cmd)
            time.sleep(0.004)
        r = self.res.pop(i)
        if not r.get("ok"): raise RuntimeError(f"{cmd}: {r.get('error')}")
        return r["result"]
    def act(self, actions, **kw):
        if isinstance(actions, dict): actions = [actions]
        return self.call("act", dict(actions=actions, **kw))
    def close(self):
        try: self.call("shutdown", timeout=3)
        except Exception: pass
def read_log(path, start=0):
    out = []
    if not os.path.exists(path): return out
    with open(path) as f:
        for l in f.read()[start:].splitlines():
            try: out.append(json.loads(l))
            except Exception: pass
    return out
def front_app():
    return subprocess.run("lsappinfo info -only name $(lsappinfo front)", shell=True, capture_output=True, text=True).stdout.strip()
