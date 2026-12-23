# Voice input without a microphone: the helper's speech code fed made-up sentences recorded with
# macOS's own voice (`say`), handed over at a microphone's pace instead of the microphone
# (ANTDRIVE_TEST_AUDIO=1, stt_start {test_audio}). No microphone is opened and no permission is asked;
# nothing is downloaded (the speech model must already be on this Mac, else the test is skipped).
#
#   python3 tests/stt_probe.py <path to antdrive-helper>            checks
#   python3 tests/stt_probe.py <path to antdrive-helper> --measure  also times the end of a sentence,
#                                                                   with and without the early flush
import json, os, queue, subprocess, sys, tempfile, threading, time

HELPER = sys.argv[1]
MEASURE = "--measure" in sys.argv
tmp = tempfile.mkdtemp(prefix="tact-stt-")
env = dict(os.environ, ANTDRIVE_ROOT=tmp, ANTDRIVE_NO_REFOCUS="1", ANTDRIVE_TEST_AUDIO="1")
p = subprocess.Popen([HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=open(os.path.join(tmp, "helper.log"), "w"),
                     text=True, env=env, bufsize=1)
events, replies = queue.Queue(), {}
def reader():
    for line in p.stdout:
        try: o = json.loads(line)
        except ValueError: continue
        o["_t"] = time.time()
        if "id" in o: replies[o["id"]] = o
        elif "event" in o: events.put(o)
threading.Thread(target=reader, daemon=True).start()
nid = [100]
def call(cmd, args=None, timeout=30):
    nid[0] += 1; i = nid[0]
    p.stdin.write(json.dumps({"id": i, "cmd": cmd, "args": args or {}}) + "\n"); p.stdin.flush()
    end = time.time() + timeout
    while time.time() < end:
        if i in replies: return replies.pop(i)
        time.sleep(0.01)
    return {"ok": False, "error": {"code": "timeout"}}
def drain():
    while not events.empty(): events.get_nowait()
def collect(seconds, until=None):
    got, end = [], time.time() + seconds
    while time.time() < end:
        try: e = events.get(timeout=0.05)
        except queue.Empty: continue
        if e["event"] != "stt_level": got.append(e)
        if until and until(e): break
    return got

bad = 0
def t(name, ok, extra=""):
    global bad
    print("ok  " if ok else "FAIL", name, f"| {extra}" if extra else ""); bad += not ok

def speech(name, text, voice="Samantha"):
    path = os.path.join(tmp, name + ".wav")
    subprocess.run(["say", "-v", voice, "-o", path, "--data-format=LEF32@16000", text], check=True)
    return path

def stereo(name, text, left, right):
    """A 2-channel file of one spoken sentence: each channel the speech times its gain (0 = silent)."""
    import wave, array
    mono = os.path.join(tmp, name + "-mono.wav")
    subprocess.run(["say", "-v", "Samantha", "-o", mono, "--data-format=LEI16@16000", text], check=True)
    with wave.open(mono, "rb") as w: a = array.array("h", w.readframes(w.getnframes()))
    out = array.array("h", [0]) * (2 * len(a))
    out[0::2] = array.array("h", (int(x * left) for x in a)); out[1::2] = array.array("h", (int(x * right) for x in a))
    path = os.path.join(tmp, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(16000); w.writeframes(out.tobytes())
    return path
def helper_log():
    try: return open(os.path.join(tmp, "helper.log")).read()
    except OSError: return ""

def zeros(name, seconds):
    import wave
    path = os.path.join(tmp, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(b"\0\0" * int(16000 * seconds))
    return path

def run(path, endpoint=900, flush="silence", chunk=20, quiet=3.5, stall=False, stuck=None, more=0.0, aec=True):
    """Listens to one file; returns (start reply, events)."""
    drain()
    r = call("stt_start", {"continuous": True, "endpoint_ms": endpoint, "aec": aec,
                           "test_audio": {"path": path, "chunk_ms": chunk, "then_quiet_s": quiet, "then_stall": stall, "stuck": stuck}}, timeout=20)
    if not r.get("ok"): return r, []
    call("stt_config", {"flush": flush})
    dur = float(subprocess.run(["afinfo", path], capture_output=True, text=True).stdout.split("estimated duration:")[1].split()[0])
    got = collect(dur + quiet + 0.3 + more)
    call("stt_stop")
    return r, got

utts = lambda ev: [e["data"] for e in ev if e["event"] == "stt_utterance"]
states = lambda ev: [e["data"] for e in ev if e["event"] == "stt_state"]
norm = lambda s: " ".join("".join(c for c in s.lower() if c.isalnum() or c.isspace()).split())

try:
    r = call("hello", {})
    t("the helper answers", r.get("ok"), r.get("error"))
    one = speech("one", "[[slnc 700]] Open the example report in Pages.")
    r, ev = run(one)
    if not r.get("ok") and "No speech model" in str(r.get("error")):
        print("SKIP no speech model on this Mac"); sys.exit(0)
    t("test audio listens without a microphone", r.get("ok"), r.get("error"))
    u = utts(ev)
    t("a sentence comes back as one utterance", len(u) == 1 and "example report" in norm(u[0]["text"]), u)
    t("  at the page's pause, not long after it", bool(u) and u[0]["silence_ms"] < 900 + 250, u and u[0]["silence_ms"])

    # Inputs with several channels: the one with the voice is heard, not always the first.
    st = stereo("right", "[[slnc 700]] Open the example report in Pages.", 0, 1)
    for aec in (True, False):
        _, ev = run(st, aec=aec)
        u = utts(ev)
        t(f"a 2-channel input with the voice on its second channel only is heard ({'with' if aec else 'without'} echo cancellation)",
          len(u) == 1 and "example report" in norm(u[0]["text"]), u or states(ev))
    n0 = len(helper_log())
    _, ev = run(stereo("louder", "[[slnc 700]] Open the example report in Pages.", 0.06, 1), aec=False)
    log_now = helper_log()[n0:]
    t("  without echo cancellation a clearly louder second channel is taken within about a second", "listening to channel 1 of 2" in log_now,
      [l for l in log_now.splitlines() if "channel" in l][:3])
    n0 = len(helper_log())
    _, ev = run(stereo("even", "[[slnc 700]] Open the example report in Pages.", 1, 0.8), aec=False)
    log_now = helper_log()[n0:]
    t("  two about as loud: no switching back and forth", "listening to channel" not in log_now and len(utts(ev)) == 1,
      [l for l in log_now.splitlines() if "channel" in l][:3])
    n0 = len(helper_log())
    _, ev = run(stereo("aecloud", "[[slnc 700]] Open the example report in Pages.", 0.06, 1), aec=True)
    log_now = helper_log()[n0:]
    t("  with echo cancellation the first (cancelled) channel is kept while it has sound", "listening to channel" not in log_now,
      [l for l in log_now.splitlines() if "channel" in l][:3])

    # Pauses inside a sentence must not split it (900 ms, the page's usual pause).
    for gap in (300, 500, 700):
        f = speech(f"gap{gap}", f"[[slnc 700]] Open the apps [[slnc {gap}]] folder")
        _, ev = run(f)
        u = utts(ev)
        t(f"a {gap} ms pause inside a sentence does not cut it", len(u) == 1 and "folder" in norm(u[0]["text"]) and "apps" in norm(u[0]["text"]), u)
    f = speech("yesno", "[[slnc 700]] Yes [[slnc 700]] no wait, the other one")
    _, ev = run(f)
    u = utts(ev)
    t("'yes ... no wait' at the long pause is one sentence", len(u) == 1 and "wait" in norm(u[0]["text"]), u)

    # Unfinished text ("... and") still waits 1.7 times the pause, flush or not.
    f = speech("open", "[[slnc 700]] Open the example report from the")
    _, ev_off = run(f, flush="off", quiet=3.0)
    _, ev_on = run(f, quiet=3.0)
    off, on = utts(ev_off), utts(ev_on)
    t("after unfinished text the sentence still waits about 1.7x the pause, with the flush as without",
      len(on) == 1 and 1400 <= on[0]["silence_ms"] <= 1530 + 250,
      f"{[(x['text'], x['silence_ms']) for x in off]} -> {[(x['text'], x['silence_ms']) for x in on]}")

    # Pauses near the page's pause: the flush may not lose words, nor split more than with no flush.
    for endpoint, gap, text in ((450, 250, "Find the example invoice [[slnc 250]] from last week"),
                                (450, 350, "Find the example invoice [[slnc 350]] from last week"),
                                (900, 1200, "Open the apps and [[slnc 1200]] the downloads folder"),
                                (900, 1000, "Copy the example file to [[slnc 1000]] the desktop")):
        f = speech(f"near{endpoint}-{gap}", "[[slnc 700]] " + text)
        _, ev_off = run(f, endpoint=endpoint, flush="off", quiet=2.5)
        _, ev_on = run(f, endpoint=endpoint, quiet=2.5)
        off, on = utts(ev_off), utts(ev_on)
        words = [w for w in norm(text.split("]]")[-1]).split() if len(w) > 3]
        has = lambda us: all(w in norm(" ".join(x["text"] for x in us)) for w in words)
        # (With no flush, the old finalize at the pause can drop what is said right after it: then a
        # second sentence with those words is the right answer, not one sentence fewer.)
        t(f"a {gap} ms pause at the {endpoint} ms setting: every word kept" + ("" if has(off) else " (the old way lost some)"),
          has(on) and (len(on) <= max(1, len(off)) or not has(off)), f"{[x['text'] for x in off]} -> {[x['text'] for x in on]}")

    # The microphone's health.
    _, ev = run(zeros("zeros", 3.0), quiet=0.5)
    s = states(ev)
    t("only zeros from the Mac's own microphone: no_input (silent)", any(x.get("state") == "no_input" and x.get("why") == "silent" for x in s), s)
    _, ev = run(one, quiet=0.5, stall=True, more=3.0)
    s = states(ev)
    t("no audio at all for 2 s: the microphone is opened again", any(x.get("state") == "restarting" and x.get("why") == "no_audio" for x in s)
      and any(x.get("state") == "listening" and x.get("restarted") == "no_audio" for x in s), s)
    drain()
    r = call("stt_start", {"continuous": True, "test_audio": {"path": one, "stuck": "aec"}}, timeout=20)
    t("an open that hangs with echo cancellation is tried again without it", r.get("ok") and r.get("result", {}).get("aec") is False, r)
    ev = collect(1.0)
    call("stt_config", {"simulate": "device_change"})
    ev += collect(1.5)
    s = states(ev)
    t("a change of default microphone opens it again", any(x.get("why") == "device_changed" for x in s)
      and any(x.get("restarted") == "device_changed" for x in s), s)
    call("stt_stop")
    # stt_stop while the microphone is still opening: the stop wins, and the next start hears.
    drain()
    nid[0] += 1; slow = nid[0]
    p.stdin.write(json.dumps({"id": slow, "cmd": "stt_start", "args": {"continuous": True, "test_audio": {"path": one, "stuck": "aec"}}}) + "\n"); p.stdin.flush()
    time.sleep(1.0)
    call("stt_stop")
    end = time.time() + 15
    while slow not in replies and time.time() < end: time.sleep(0.05)
    r = replies.pop(slow, {})
    t("stt_stop during a slow open: the open ends not listening", r.get("ok") and r.get("result", {}).get("listening") is False, r)
    _, ev = run(one)
    u = utts(ev)
    t("  and the next start hears the sentence", len(u) == 1 and "example report" in norm(u[0]["text"]), u)
    t0 = time.time()
    r = call("stt_start", {"continuous": True, "test_audio": {"path": one, "stuck": "always"}}, timeout=20)
    took = time.time() - t0
    t("an open that always hangs fails with mic_timeout instead of hanging", not r.get("ok") and r.get("error", {}).get("code") == "mic_timeout" and took < 12,
      f"{r.get('error')} after {took:.1f} s")

    if MEASURE:
        phrases = [("m1", "[[slnc 700]] Open the example report in Pages."),
                   ("m2", "[[slnc 700]] Search the web for weather in example city."),
                   ("m3", "[[slnc 700]] Scroll down a bit."),
                   ("m4", "[[slnc 700]] Make a new note called groceries."),
                   ("m5", "[[slnc 700]] Send the draft to the example team [[slnc 400]] tomorrow morning")]
        files = [(n, speech(n, s)) for n, s in phrases]
        print("\nend of sentence: ms from the last loud buffer to stt_utterance (silence_ms), median of 5 phrases")
        print(f"{'pause':>6} {'chunk':>6} {'flush':>9} {'median':>7}  each   same text as no flush   flush->final ms")
        for endpoint in (900, 450):
            for chunk in (20, 100):
                base = None
                for flush in ("off", "silence"):
                    ms, texts, back = [], [], []
                    for n, f in files:
                        _, ev = run(f, endpoint=endpoint, flush=flush, chunk=chunk, quiet=2.5)
                        u = utts(ev)
                        ms.append(u[-1]["silence_ms"] if u else -1)
                        texts.append(norm(" ".join(x["text"] for x in u)))
                        back += [e["data"]["after_flush_ms"] for e in ev if e["event"] == "stt_final" and "after_flush_ms" in e["data"] and flush != "off"]
                    if flush == "off": base = texts
                    same = sum(a == b for a, b in zip(texts, base))
                    print(f"{endpoint:>6} {chunk:>6} {flush:>9} {sorted(ms)[len(ms) // 2]:>7}  {ms}  {same}/{len(files)}  {sorted(back)}")
finally:
    try: call("shutdown", timeout=3)
    except Exception: pass
    p.kill()
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
