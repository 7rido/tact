#!/bin/zsh
# Long-task test: a four-screen wizard on a local test page, first the old way (one plan per screen),
# then with "long plans" on (targets found by name, waiting done on the Mac).
# Nothing is sent or submitted. Hands off the mouse and keyboard, about 3 minutes.
# Log: ~/AntdriveTests/run_long.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_long.log; : > $OUT
need_terminal_access; need_helper_10
cp $PREFS $T/.prefs.before-long.json; cp ~/.antdrive/macros.json $T/.macros.before-long.json 2>/dev/null
restore_on_exit $T/.prefs.before-long.json $T/.macros.before-long.json
TASK='On this local test page (nothing is sent anywhere), go through the wizard: name Ada Test, plan Pro, tick the notes box, then press Finish and wait until it says complete.'
rm -f $T/.long_rows
for PASS in off on; do
  say_out "--- Long plans $PASS"
  drop_macros wizard
  setprefs late=$([ $PASS = on ] && echo true || echo false) ocr=false windowLooks=false live=false outOfSight=false speed=default
  restart
  for N in 1 2; do
    drop_macros wizard
    open -a Safari $T/wizard.html; sleep 4
    run "$TASK"; sleep 3
    TITLE=$(ax Safari AXWindow | grep -o 'Antdrive wizard test[^|]*' | head -1)
    if echo "$TITLE" | grep -q 'complete · Ada Test · Pro · read'; then R=PASS; else R="FAIL ($TITLE)"; fi
    echo "$PASS|$N|$R|$STATS" >> $T/.long_rows
    say_out "    run $N: $R · ${STATS//|/ · }"
    close_test_tabs; sleep 1
  done
done
say_out ""
python3 -I - $T/.long_rows <<'PY' | tee -a $OUT
import sys
print("%-12s | %-3s | %-6s | %-7s | %-5s | %-10s | %-13s" % ("Long plans","Run","Result","Total","Plans","Thinking s","Found by name"))
for l in open(sys.argv[1]):
    p,n,r,tot,plans,img,model,fa,finds,read,film=(l.rstrip("\n").split("|")+[""]*11)[:11]
    print("%-12s | %-3s | %-6s | %-7s | %-5s | %-10s | %-13s" % (p,n,r[:6],tot,plans,model,finds))
PY
restore_and_restart
finish
