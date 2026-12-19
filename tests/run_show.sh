#!/bin/zsh
# "Show me once" test. On a test window of its own, the script plays the person: it tells Antdrive
# "watch me …", presses a button and types into a field with plain mouse and keyboard input, says
# "done", then asks Antdrive to do the same thing by name and checks the window got it a second time.
# Nothing real is touched. Hands off the mouse and keyboard, about 2 minutes.
# Log: ~/AntdriveTests/run_show.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_show.log; : > $OUT
need_terminal_access; need_helper_10
if ! printf '%s\n' '{"id":1,"cmd":"hello"}' '{"id":2,"cmd":"shutdown"}' | ~/.antdrive/bin/antdrive-helper 2>/dev/null | grep -q '"version":"0.1[1-9]'; then say_out "STOP: this test needs Antdrive Helper 0.11."; exit 1; fi
cp $PREFS $T/.prefs.before-show.json; cp ~/.antdrive/macros.json $T/.macros.before-show.json 2>/dev/null
restore_on_exit $T/.prefs.before-show.json $T/.macros.before-show.json
NAME='press the test button and write a note'
drop_macros "test button"
restart
TLOG=$T/.testtarget-show.jsonl; rm -f $TLOG
$S/AntdriveTestTarget $TLOG --front >/dev/null 2>&1 &
TT=$!
sleep 2.5
read BX BY <<< $(python3 -I -c 'import json,sys;e=json.loads(open(sys.argv[1]).readline());print(*e["button_origin"])' $TLOG)
tt() { python3 -I - $TLOG "$@" <<'PY'
import json,sys
ev=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
presses=max([e.get("presses",0) for e in ev if e["ev"]=="button"] or [0])
field=([e.get("value","") for e in ev if e["ev"]=="field"] or [""])[-1]
print(f"{presses}|{field}")
PY
}
say_out "--- 1. Showing it once"
run "watch me $NAME"
say_out "    Antdrive: $(tail -c +$((M+1)) $ALOG | grep -o '"say":"[^"]*"' | tail -1 | cut -c8-200)"
$S/clickat $((BX+50)) $((BY+14)); sleep 0.6           # the "Press me" button
$S/clickat $((BX+349)) $((BY+16)); sleep 0.6          # the "Test field"
$S/typekeys "note one"; sleep 1.6
run "done"
SAID=$(tail -c +$((M+1)) $ALOG | grep -o '"say":"[^"]*"' | tail -1 | cut -c8-260)
say_out "    Antdrive: $SAID"
tail -c +$((M+1)) $ALOG | grep '"demo":"saved"' | python3 -I -c 'import sys,json
for l in sys.stdin:
    for i,st in enumerate(json.loads(l)["steps"]): print("      step %d: %s" % (i+1, json.dumps(st)[:120]))' | tee -a $OUT
R1=$(tt)
if [ "${R1%%|*}" = "1" ] && [ "${R1#*|}" = "note one" ]; then say_out "    the test window saw the person's demonstration: 1 press, field \"note one\""; else say_out "    CHECK the demonstration itself: window saw $R1"; fi
if echo "$SAID" | grep -q "Got it"; then say_out "    PASS recorded and saved"; else say_out "    FAIL not saved"; fi
say_out "--- 2. Asking for it by name"
run "$NAME"
say_out "    Antdrive: $(tail -c +$((M+1)) $ALOG | grep -o '"say":"[^"]*"' | tail -1 | cut -c8-200)"
say_out "    $(tail -c +$((M+1)) $ALOG | grep '"stats"' | tail -1 | python3 -I -c 'import sys,json;l=sys.stdin.read().strip();print(json.loads(l)["stats"][:120] if l else "?")')"
sleep 1
R2=$(tt)
if [ "${R2%%|*}" = "2" ] && [ "${R2#*|}" = "note onenote one" ]; then say_out "    PASS repeated: 2 presses, and the field got the note a second time"; else say_out "    FAIL repeat: window saw presses|field = $R2"; fi
say_out "--- 3. Listing and forgetting"
run "what have I shown you?"
say_out "    Antdrive: $(tail -c +$((M+1)) $ALOG | grep -o '"say":"[^"]*"' | tail -1 | cut -c8-200)"
run "forget how to $NAME"
say_out "    Antdrive: $(tail -c +$((M+1)) $ALOG | grep -o '"say":"[^"]*"' | tail -1 | cut -c8-200)"
kill $TT 2>/dev/null; rm -f $TLOG
restore_and_restart
finish
