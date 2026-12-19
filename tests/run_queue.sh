#!/bin/zsh
# Queue and schedules test, on local test pages in Safari. Nothing is sent, submitted or deleted.
#   1. Two tasks scheduled "in 1 minute" on the slider page: each must announce itself, run, and
#      run one after the other (the slider ends on the second value).
#   2. A task scheduled "in 1 minute" comes due while the wizard task is running: it must wait in
#      the queue and start only after the wizard has finished.
# Hands off the mouse and keyboard, about 5 minutes. Log: ~/AntdriveTests/run_queue.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_queue.log; : > $OUT
need_terminal_access; need_helper_10
cp $PREFS $T/.prefs.before-queue.json; cp ~/.antdrive/macros.json $T/.macros.before-queue.json 2>/dev/null
cp ~/.antdrive/schedule.json $T/.schedule.before-queue.json 2>/dev/null || echo "[]" > $T/.schedule.before-queue.json
restore_on_exit $T/.prefs.before-queue.json $T/.macros.before-queue.json
SAVED_SCHED=$T/.schedule.before-queue.json   # put back with the rest, whatever happens
echo "[]" > ~/.antdrive/schedule.json     # the test starts from an empty schedule; yours comes back at the end
drop_macros wizard slider
setprefs late=true ocr=false windowLooks=false live=false outOfSight=false speed=default schedPaused=false
restart
said() { tail -c +$((M+1)) $ALOG | python3 -I -c '
import sys,json
s=""
for l in sys.stdin:
    try: e=json.loads(l)
    except Exception: continue
    if "say" in e: s=e["say"]
print(s[:170])'; }
say_out "--- 1. Two scheduled tasks, one after the other"
open -a Safari $T/dragdrop.html; sleep 4
M0=$(wc -c < $ALOG)
run 'in 1 minute, set the volume slider to 70'; say_out "    Antdrive: $(said)"
run 'in 1 minute, set the volume slider to 20'; say_out "    Antdrive: $(said)"
run "what's scheduled?"; say_out "    Antdrive: $(said)"
say_out "    waiting for both to come due and run (about 100 s)…"
for i in {1..75}; do [ $(tail -c +$((M0+1)) $ALOG | grep -c '"scheduled_start"') -ge 2 ] && break; sleep 2; done
sleep 6
STARTS=$(tail -c +$((M0+1)) $ALOG | grep -c '"scheduled_start".*"started":true')
if [ "$STARTS" = "2" ]; then say_out "    PASS both announced themselves and started"; else say_out "    FAIL scheduled starts seen: $STARTS of 2"; fi
if ax Safari AXStaticText | grep -q 'Slider value: 20'; then say_out "    PASS ran in order: the slider ended on the second value, 20"; else say_out "    FAIL slider ($(ax Safari AXStaticText | grep 'Slider value' | head -1))"; fi
run "what's scheduled?"; S2=$(said); say_out "    Antdrive: $S2"
if echo "$S2" | grep -q "Nothing is scheduled"; then say_out "    PASS one-off schedules were removed after running"; else say_out "    FAIL schedules left over"; fi
close_test_tabs
say_out "--- 2. A scheduled task that comes due while another task runs"
open -a Safari $T/wizard.html; sleep 4
M1=$(wc -c < $ALOG)
run 'in 1 minute, scroll down a little'; say_out "    Antdrive: $(said)"; T0=$(date +%s)
while [ $(( $(date +%s) - T0 )) -lt 50 ]; do sleep 1; done
run 'On this local test page (nothing is sent anywhere), go through the wizard: name Ada Test, plan Pro, tick the notes box, then press Finish and wait until it says complete.'
sleep 18
tail -c +$((M1+1)) $ALOG | python3 -I -c '
import sys,json
ev=[]
for l in sys.stdin:
    try: ev.append(json.loads(l))
    except Exception: pass
wiz=[e for e in ev if "metrics" in e and "wizard" in e.get("task","")]
queued=[e for e in ev if "queued" in e]; start=[e for e in ev if "scheduled_start" in e]
ran=[e for e in ev if "say" in e and e.get("task","").startswith("scroll down")]
wstart=[e for e in ev if e.get("task","").startswith("On this local test page") and "say" not in e]
if not (wiz and queued and start):
    print("    FAIL missing pieces: wizard finished %d, queued %d, scheduled start %d" % (len(wiz),len(queued),len(start))); sys.exit()
during = wstart and wstart[0]["t"] < queued[0]["t"] < wiz[0]["t"]
after = start[0]["t"] > wiz[0]["t"]
if during and after: print("    PASS it came due %.1f s into the wizard, waited, and started %.1f s after the wizard finished" % ((queued[0]["t"]-wstart[0]["t"])/1000, (start[0]["t"]-wiz[0]["t"])/1000))
elif after: print("    NOT EXERCISED: it came due after the wizard had already finished (timing); it did run afterwards")
else: print("    FAIL it started before the wizard finished")
print("    wizard: " + wiz[0].get("stats","")[:90])
print("    scheduled task ran: " + (ran[0]["say"] if ran else "no result seen"))' | tee -a $OUT
close_test_tabs
restore_and_restart
finish
