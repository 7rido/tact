# Shared by the Antdrive test scripts (zsh). Test pages and scratch files only; every approval is
# answered Cancel; nothing is sent, submitted or deleted.
T=~/AntdriveTests
S=$T/tools
ALOG=~/Library/Logs/Antdrive/actions-$(date -u +%F).jsonl
APPID=com.anthropic.claudefordesktop.artifact-app.65f7cc890701754fdde919c80fcb404a
PREFS=~/.antdrive/prefs.json
say_out() { echo "$@" | tee -a $OUT; }
need_terminal_access() {
  if ! $S/axwin 1 | grep -q "trusted true"; then
    say_out "STOP: this Terminal has no Accessibility permission (System Settings > Privacy & Security > Accessibility). Turn it on, quit and reopen Terminal, and run this again."; exit 1
  fi
}
need_helper_10() {
  if ! printf '%s\n' '{"id":1,"cmd":"hello"}' '{"id":2,"cmd":"shutdown"}' | ~/.antdrive/bin/antdrive-helper 2>/dev/null | grep -q '"version":"0.1[0-9]'; then
    say_out "STOP: Antdrive Helper 0.10 is not installed yet."; exit 1
  fi
}
setprefs() { # key=value ... (true/false/numbers/strings)
  python3 -I - "$@" <<'PY'
import json,os,sys
p=os.path.expanduser("~/.antdrive/prefs.json"); d=json.load(open(p))
for kv in sys.argv[1:]:
    k,v=kv.split("=",1)
    d[k]={"true":True,"false":False}.get(v, v)
json.dump(d,open(p,"w"))
PY
}
# The end of a test: Antdrive is quit FIRST (it keeps its switches in memory and may write them out),
# then the saved files go back, then it is reopened on them. Prints what is on afterwards.
restore_and_restart() {
  osascript -e "quit app id \"$APPID\"" 2>/dev/null; sleep 4
  put_back
  start_antdrive
  say_out "Settings are back as they were (switches on now: $(python3 -I -c 'import json,os;d=json.load(open(os.path.expanduser("~/.antdrive/prefs.json")));n={"late":"long plans","ocr":"screen reading","windowLooks":"window pictures","live":"live view","outOfSight":"out of sight"};print(", ".join(v for k,v in n.items() if d.get(k) is True) or "none")'))."
}
restart() { # quits and reopens Antdrive so it loads prefs.json and the installed helper
  osascript -e "quit app id \"$APPID\"" 2>/dev/null; sleep 4
  start_antdrive
}
start_antdrive() {
  local START=$(wc -c < $ALOG 2>/dev/null || echo 0)
  open -g "$HOME/Applications/Claude Apps/Antdrive.app"
  say_out "    Restarting Antdrive. If Claude asks whether to keep allowing Antdrive to run commands, or to update it, answer it now (waiting up to 3 minutes)…"
  for i in {1..90}; do tail -c +$((START+1)) $ALOG 2>/dev/null | grep -q 'helper swift v0.1[0-9]' && break; sleep 2; done
  if ! tail -c +$((START+1)) $ALOG 2>/dev/null | grep -q 'helper swift v0.1[0-9]'; then say_out "STOP: Antdrive didn't start with helper 0.10 (is it waiting for an OK, or still on the old version?)"; exit 1; fi
  sleep 6
  say_out "    Antdrive restarted · $(tail -c +$((START+1)) $ALOG | grep -o '"ui":"labs: [^"]*"' | tail -1)"
}
ax() { $S/axfind $(pgrep -x $1 | head -1) $2 2>/dev/null | cut -d' ' -f6- ; }
run() { # $1 task -> sets STATS "total|plans|images|model s|first action s|found by name|read as text|film|pixel reads"
  echo "=== $1 | $(date +%T)" >> $OUT; M=$(wc -c < $ALOG 2>/dev/null || echo 0)
  if ! python3 -I $S/pilldrive.py "$1" "no,no,no,no" >> $OUT 2>&1; then
    say_out "STOP: the test could not type its task into Antdrive (its panel or floating button was not found, or the typing failed). Nothing was measured."; exit 1
  fi
  STATS=$(tail -c +$((M+1)) $ALOG | python3 -I -c '
import sys,json
m=None;st=""
for l in sys.stdin:
    try: e=json.loads(l)
    except Exception: continue
    if "metrics" in e: m=e["metrics"]; st=e.get("stats","")
if not m: print("?|?|?|?|?|0|0|0|-"); sys.exit()
kind="no model" if (m.get("macro") or m.get("tactic")) else str(m.get("plans",0))
fa=m.get("firstActionAt")
print("|".join([st.split(" · ")[0], kind, str(m.get("images",0)), "%.1f"%(m.get("modelMs",0)/1000), ("%.1f"%(fa/1000)) if fa is not None else "-", str(m.get("finds",0)), str(m.get("readAsText",0)), str(m.get("filmFrames",0)), ("%dx %.1fs"%(m["reads"],m.get("readMs",0)/1000)) if m.get("reads") else "-"]))')
  sleep 1
}
drop_macros() { # forget remembered tasks whose words contain any of the given words, so each pass plans fresh
  python3 -I - "$@" <<'PY'
import json,os,sys
p=os.path.expanduser("~/.antdrive/macros.json")
try: d=json.load(open(p))
except Exception: d={}
json.dump({k:v for k,v in d.items() if not any(w in k for w in sys.argv[1:])},open(p,"w"))
PY
}
# Whatever happens (a STOP, ctrl+c), the settings and remembered tasks from before the test come back.
# The running Antdrive keeps its switches in memory and would write them out again, so when a test
# ends early Antdrive is quit before the files are put back; it loads the old settings when reopened.
# (The traps are set here, at the top level of this file: in zsh a trap set inside a function fires
# when that function returns, which undid the saving at once on 18 Dec and left a switch on.)
SAVED_PREFS=""; SAVED_MACROS=""; SAVED_SCHED=""
trap bail EXIT
trap 'bail; exit 130' INT TERM
restore_on_exit() { SAVED_PREFS=$1; SAVED_MACROS=$2; }
put_back() {
  [ -n "$SAVED_PREFS" ] && [ -f "$SAVED_PREFS" ] && cp "$SAVED_PREFS" $PREFS
  [ -n "$SAVED_MACROS" ] && [ -f "$SAVED_MACROS" ] && cp "$SAVED_MACROS" ~/.antdrive/macros.json
  [ -n "$SAVED_SCHED" ] && [ -f "$SAVED_SCHED" ] && cp "$SAVED_SCHED" ~/.antdrive/schedule.json
  SAVED_PREFS=""; SAVED_MACROS=""; SAVED_SCHED=""
}
bail() { # the test ended before its own clean-up
  [ -z "$SAVED_PREFS" ] && return
  osascript -e "quit app id \"$APPID\"" 2>/dev/null; sleep 3
  put_back
  say_out "The test ended early. Antdrive was quit and its settings are back as they were: open Antdrive again when you want it."
}
close_test_tabs() { osascript -e 'tell application "Safari" to close (every tab of every window whose name starts with "Antdrive")' 2>>$OUT; }
finish() { say_out "=== ALL DONE $(date +%T)"; say_out "Now turn Terminal's Accessibility permission off again."; }
