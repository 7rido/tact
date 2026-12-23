# The helper's input-safety rules, checked without a screen: which field labels read like a password,
# which apps are always hidden, how typed text splits at line breaks, and when macOS Secure Input stops
# typing (a stand-in, tests/secureinput.swift, turns it on for a moment). Runs the built helper in a
# stand-in home under tests/nokeychain.sb (like keys_standin.py), and sends it no observe, so nothing is
# typed, clicked, opened or looked at on this Mac. (Its one act, with a macOS prompt faked by
# ANTDRIVE_TEST_SYSTEM_PROMPT=1, is a wait and a click with no observation to aim at: nothing is sent.)
#   python3 tests/input_safety.py <path to antdrive-helper>
# On CI (CI=1) it also asks act to open a password manager, to see the refusal end to end: a fresh
# runner has nothing to lose if that ever went wrong. Never on a real Mac.
import json, os, subprocess, sys, tempfile, threading
HELPER = sys.argv[1]
SB = os.path.join(os.path.dirname(os.path.abspath(__file__)), "nokeychain.sb")
ON_CI = os.environ.get("CI") == "true" or os.environ.get("CI") == "1"

labels_yes = ["Password", "Enter your password", "New Password:", "Passcode", "PIN", "Enter PIN", "CVV", "CVC2",
              "Security code", "One-time code", "Verification Code", "6-digit verification code", "2FA",
              "Passwort", "Contraseña", "Mot de passe", "Passphrase", "OTP"]
labels_no = ["Pinned messages", "Spinner", "Shipping address", "Search", "Username", "Email", "Message",
             "Postcode", "Zip code", "Promo code", "Passport number", "Topic", "Opinion", "", "Forgotten?"]
hidden_yes = ["com.apple.Passwords", "com.apple.keychainaccess", "com.apple.SecurityAgent",
              "com.apple.LocalAuthentication.UIAgent", "com.1password.1password", "com.agilebits.onepassword7",
              "com.bitwarden.desktop", "org.keepassxc.keepassxc", "COM.BITWARDEN.DESKTOP"]
hidden_no = ["com.apple.TextEdit", "com.apple.Safari", "com.apple.finder", "com.example.passwords-notes", ""]

cmds = [{"id": 1, "cmd": "safety_selftest", "args": {"labels": labels_yes + labels_no}},
        {"id": 2, "cmd": "safety_selftest", "args": {"bundle_ids": hidden_yes + hidden_no}},
        {"id": 3, "cmd": "safety_selftest", "args": {"text": "hello"}},
        {"id": 4, "cmd": "safety_selftest", "args": {"text": "line one\r\nline two\rline three\nend"}},
        {"id": 5, "cmd": "safety_selftest", "args": {"text": "first\nsecond\n", "bundle_id": "com.tinyspeck.slackmacgap"}},
        {"id": 6, "cmd": "safety_selftest", "args": {"text": "first\nsecond\n", "bundle_id": "com.apple.TextEdit"}},
        {"id": 7, "cmd": "safety_selftest", "args": {"text": "a\n\n", "bundle_id": "com.hnc.Discord"}},
        {"id": 8, "cmd": "safety_selftest", "args": {"text": "hi\nthere", "bundle_id": "com.apple.MobileSMS"}},
        {"id": 9, "cmd": "safety_selftest", "args": {"text": "\r\n"}},
        {"id": 13, "cmd": "safety_selftest", "args": {"text": "Thanks!\n", "bundle_id": "com.apple.MobileSMS"}},
        {"id": 14, "cmd": "safety_selftest", "args": {"text": "one\r\ntwo\r\n", "bundle_id": "com.microsoft.teams2"}},
        {"id": 15, "cmd": "safety_selftest", "args": {"text": "search words\n", "bundle_id": "com.google.Chrome"}},
        {"id": 12, "cmd": "safety_selftest", "args": {"app_names": ["Passwords", "Keychain Access", "keychain access.app",
                                                                  "com.1password.1password", "TextEdit", "Calculator"]}},
        {"id": 16, "cmd": "safety_selftest", "args": {"prompt_windows": [
            ["com.apple.SecurityAgent", "SecurityAgent", 420, 260, 1], [None, "SecurityAgent", 420, 260, 1],
            ["com.apple.LocalAuthentication.UIAgent", "coreautha", 300, 200, 1], [None, "universalAccessAuthWarn", 500, 200, 1],
            ["com.apple.UserNotificationCenter", "UserNotificationCenter", 420, 180, 1], [None, "CoreServicesUIAgent", 500, 240, 1],
            ["com.apple.loginwindow", "loginwindow", 480, 220, 1],
            # not prompts: other apps, near-miss names, tiny or invisible windows, the lock screen's shield
            ["com.apple.notificationcenterui", "Notification Center", 360, 120, 1], ["com.apple.TextEdit", "TextEdit", 600, 400, 1],
            [None, "SecurityAgentHelper", 420, 260, 1], ["com.example.securityagent", "Example", 420, 260, 1],
            ["com.apple.SecurityAgent", "SecurityAgent", 40, 40, 1], ["com.apple.SecurityAgent", "SecurityAgent", 420, 260, 0],
            ["com.apple.loginwindow", "loginwindow", 2560, 1440, 1]],
            "system_prompt_now": True}},
        {"id": 17, "cmd": "safety_selftest", "args": {"pill_events": [[0x414E544452495645, 0], [0x414E544452495645, 4242], [0, -1], [0, 0], [0, 4242], [7, 4242]]}}]
n_prompt_yes = 7

root = tempfile.mkdtemp(prefix="tact-safety-")
env = dict(os.environ, ANTDRIVE_ROOT=root, ANTDRIVE_NO_REFOCUS="1")
def helper(cmds):
    # Stdin stays open until every command has answered (act answers later, from its own queue).
    p = subprocess.Popen(["sandbox-exec", "-f", SB, HELPER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                         stderr=subprocess.DEVNULL, text=True, env=env)
    p.stdin.write("\n".join(json.dumps(c) for c in cmds) + "\n"); p.stdin.flush()
    out, want = {}, {c["id"] for c in cmds}
    timer = threading.Timer(60, p.kill); timer.start()
    for l in p.stdout:
        try: o = json.loads(l)
        except ValueError: continue
        if "id" in o: out[o["id"]] = o.get("result", o.get("error", {}))
        if want <= out.keys(): break
    timer.cancel()
    p.stdin.close(); p.wait(timeout=10)
    return out
got = helper(cmds)
bad = 0
def t(name, ok, extra=""):
    global bad
    print("ok  " if ok else "FAIL", name, f"| {extra}" if extra else ""); bad += not ok

pl = got.get(1, {}).get("password_like", [])
t("labels that read like a password, PIN or code are refused", pl[:len(labels_yes)] == [True] * len(labels_yes),
  [l for l, v in zip(labels_yes, pl) if not v])
t("  ordinary labels are not (whole words only)", pl[len(labels_yes):] == [False] * len(labels_no),
  [l for l, v in zip(labels_no, pl[len(labels_yes):]) if v])
hd = got.get(2, {}).get("hidden", [])
t("password managers and sign-in prompts are always hidden", hd[:len(hidden_yes)] == [True] * len(hidden_yes), hd)
t("  other apps are not", hd[len(hidden_yes):] == [False] * len(hidden_no), hd)
plan = lambda i: got.get(i, {}).get("plan")
keys = lambda i: [x["key"] for x in plan(i) or [] if "key" in x]
t("plain text is typed as it is", plan(3) == [{"text": "hello"}], plan(3))
t("outside chat apps line breaks stay typed characters, \\r\\n and \\r made \\n",
  plan(4) == [{"text": "line one\nline two\nline three\nend"}], plan(4))
t("  a lone \\r\\n is one typed \\n", plan(9) == [{"text": "\n"}], plan(9))
t("  a browser gets no key press either", plan(15) == [{"text": "search words\n"}], plan(15))
t("in a chat app an inner line break is shift+Return, a final one stays a typed \\n",
  plan(5) == [{"text": "first"}, {"key": "shift+Return"}, {"text": "second\n"}], plan(5))
t("  elsewhere nothing is a key", plan(6) == [{"text": "first\nsecond\n"}], plan(6))
t("  two at the end: a new line, then a typed \\n", plan(7) == [{"text": "a"}, {"key": "shift+Return"}, {"text": "\n"}], plan(7))
t("  Messages takes option+Return for a new line", plan(8) == [{"text": "hi"}, {"key": "alt+Return"}, {"text": "there"}], plan(8))
t("  Thanks!\\n in Messages presses no key", plan(13) == [{"text": "Thanks!\n"}], plan(13))
t("  \\r\\n in Teams: one new line inside, a typed \\n at the end", plan(14) == [{"text": "one"}, {"key": "shift+Return"}, {"text": "two\n"}], plan(14))
allk = [k for i in (3, 4, 5, 6, 7, 8, 9, 13, 14, 15) for k in keys(i)]
t("typing never presses a plain Return", "Return" not in allk, allk)
# Secure Input: a stand-in turns it on; typing is refused for the app macOS names as its holder only.
si_bin = os.path.join(root, "secureinput")
c = subprocess.run(["swiftc", "-O", "-o", si_bin, os.path.join(os.path.dirname(os.path.abspath(__file__)), "secureinput.swift")],
                   capture_output=True, text=True)
if c.returncode != 0:
    t("the Secure Input stand-in builds", False, c.stderr[-400:])
else:
    si = subprocess.Popen([si_bin], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    try:
        st = json.loads(si.stdout.readline() or "{}")
        if not st.get("on"):
            print("skip Secure Input (it could not be turned on here: no login session?)", st)
        else:
            h = st.get("holder", 0)
            other = 1 if h != 1 else 2
            r = helper([{"id": 1, "cmd": "safety_selftest", "args": {"secure_input_pids": [h]}},
                        {"id": 2, "cmd": "safety_selftest", "args": {"secure_input_pids": [other]}}])
            t("Secure Input held by the app keys go to: typing refused", h > 0 and r.get(1, {}).get("secure_input") == {"on": True, "blocks": True}, (h, r.get(1)))
            t("  held by another app: typing goes on", r.get(2, {}).get("secure_input") == {"on": True, "blocks": False}, r.get(2))
    finally:
        try: si.stdin.close()
        except Exception: pass
        si.wait(timeout=10)
    r = helper([{"id": 1, "cmd": "safety_selftest", "args": {"secure_input_pids": [os.getpid()]}}])
    si_off = r.get(1, {}).get("secure_input", {})
    t("  once it is off, nothing is refused for it", si_off.get("blocks") is False, si_off)
hn = got.get(12, {}).get("hidden_names")
t("open_app knows Passwords and Keychain Access by name (Keychain Access is outside the app folders)",
  hn == [True, True, True, True, False, False], hn)
sp = got.get(16, {}).get("system_prompt", [])
t("macOS password and permission prompts are known by owner (bundle id or process name)", sp[:n_prompt_yes] == [True] * n_prompt_yes, sp)
t("  other windows are not (exact names, big enough, visible, not the lock screen)", sp[n_prompt_yes:] == [False] * (len(sp) - n_prompt_yes) and len(sp) > n_prompt_yes, sp)
if got.get(16, {}).get("system_prompt_now") is False: t("  and none is on screen now", True)
else: print("skip   a macOS prompt seems to be on screen now:", got.get(16, {}).get("system_prompt_now"))
te = got.get(17, {})
t("the pill's yes buttons know Tact's own clicks: tagged, or posted by the helper itself", te.get("tact_event") == [True, True, True, False, False, False], te.get("tact_event"))
t("  also as the NSEvent the button gets", te.get("tact_nsevent") == {"tagged": True, "untagged_here": True}, te.get("tact_nsevent"))
# A prompt on screen (forced by ANTDRIVE_TEST_SYSTEM_PROMPT=1): act refuses input steps, waiting still works.
# The click has no observation to aim at, so even a helper without the rule sends nothing.
env_sp = dict(env, ANTDRIVE_TEST_SYSTEM_PROMPT="1")
def helper_env(e, cmds):
    global env
    saved, env = env, e
    try: return helper(cmds)
    finally: env = saved
r = helper_env(env_sp, [{"id": 1, "cmd": "act", "args": {"actions": [{"action": "wait", "duration": 0.05}, {"action": "left_click", "coordinate": [1, 1]}]}}]).get(1, {})
res = r.get("results", [{}, {}])
t("while a macOS prompt shows, a click is refused with system_prompt", len(res) == 2 and res[1].get("ok") is False and str(res[1].get("error", "")).startswith("system_prompt"), res)
t("  and a wait still runs", bool(res) and res[0].get("ok") is True, res[:1])
hp = helper([{"id": 1, "cmd": "hello"}]).get(1, {}).get("permissions", {})
t("hello still reports accessibility as a yes or no (this macOS: no accessibility_all_apps)", isinstance(hp.get("accessibility"), bool), hp)
if ON_CI:
    for i, name in [(10, "Passwords"), (11, "Keychain Access")]:
        # One act per helper: a second act while the first still runs would be refused as busy.
        r = helper([{"id": i, "cmd": "act", "args": {"actions": [{"action": "open_app", "name": name}]}}]).get(i, {}).get("results", [{}])[0]
        t(f"act won't open {name}", r.get("ok") is False and "password manager" in str(r.get("error")), r)
else:
    print("skip act open_app refusals (CI only: on a real Mac a mistake would open the app)")
print("ALL OK" if not bad else f"{bad} FAILED"); sys.exit(1 if bad else 0)
