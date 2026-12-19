#!/bin/zsh
# Live view test: a red hand turns on a dial on a local test page; Antdrive is asked which way. One
# still picture can't tell, a short filmstrip can. Four questions with live view off, four with it on.
# The right answers are kept out of this Terminal window until the end: Antdrive's pictures show the
# whole screen, and on 18 Dec it read an earlier answer off the Terminal behind the page.
# Nothing is clicked, sent or submitted. Hands off the mouse and keyboard, about 5 minutes.
# Log: ~/AntdriveTests/run_live.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_live.log; : > $OUT
clear
need_terminal_access; need_helper_10
cp $PREFS $T/.prefs.before-live.json; cp ~/.antdrive/macros.json $T/.macros.before-live.json 2>/dev/null
restore_on_exit $T/.prefs.before-live.json $T/.macros.before-live.json
rm -f $T/.live_rows
for PASS in off on; do
  say_out "--- Live view $PASS"
  drop_macros hand dial
  setprefs late=false ocr=true windowLooks=false live=$([ $PASS = on ] && echo true || echo false) outOfSight=false speed=default
  python3 -I -c 'import json,os;p=os.path.expanduser("~/.antdrive/prefs.json");d=json.load(open(p));d["imgStats"]={k:v for k,v in d.get("imgStats",{}).items() if "Antdrive" not in k};json.dump(d,open(p,"w"))'
  restart
  for N in 1 2 3 4; do
    drop_macros hand dial
    open -a Safari $T/moving.html; sleep 4; T0=$(date +%s)
    run 'Look at the page: is the red hand on the dial turning clockwise or counterclockwise? Just tell me, do not click anything.'
    SAID=$(tail -c +$((M+1)) $ALOG | python3 -I -c '
import sys,json
s=""
for l in sys.stdin:
    try: e=json.loads(l)
    except Exception: continue
    if "metrics" in e: s=e.get("say","")
print(s.replace("|"," ")[:160])')
    # The page tells the truth in its title 25 s after it loaded.
    while [ $(( $(date +%s) - T0 )) -lt 27 ]; do sleep 1; done
    TRUTH=$(ax Safari AXWindow | grep -o 'the hand turned [a-z]*' | head -1 | awk '{print $4}')
    # The first sentence is the answer; what follows explains it and may name both directions.
    ANS=$(echo "$SAID" | tr 'A-Z' 'a-z' | python3 -I -c 'import sys,re
t=re.split(r"(?<=[.!?])\s", sys.stdin.read().strip())[0]
if re.search(r"can.t tell|cannot tell|not sure|unable|can.t determine|cannot determine", t): print("no answer")
elif re.search(r"counter-?\s?clockwise|anti-?clockwise", t): print("counterclockwise")
elif "clockwise" in t: print("clockwise")
else: print("no answer")')
    if [ -z "$TRUTH" ]; then R="UNVERIFIED"; elif [ "$ANS" = "$TRUTH" ]; then R="RIGHT"; elif [ "$ANS" = "no answer" ]; then R="NO ANSWER"; else R="WRONG"; fi
    echo "$PASS|$N|$R|$TRUTH|$ANS|$STATS|$SAID" >> $T/.live_rows
    echo "    question $N: $R (the hand turned ${TRUTH:-?}, Antdrive said: $SAID) · ${STATS//|/ · }" >> $OUT
    echo "    question $N done"
    close_test_tabs; sleep 1
  done
done
say_out ""
python3 -I - $T/.live_rows <<'PY' | tee -a $OUT
import sys
rows=[l.rstrip("\n").split("|") for l in open(sys.argv[1])]
print("%-9s | %-3s | %-10s | %-16s | %-16s | %-7s | %-5s | %-11s | %s" % ("Live view","Q","Result","Truth","Answer","Total","Plans","Screenshots","Film frames"))
for r in rows:
    p,n,res,truth,ans,tot,plans,img,model,fa,finds,read,film=(r+[""]*13)[:13]
    print("%-9s | %-3s | %-10s | %-16s | %-16s | %-7s | %-5s | %-11s | %s" % (p,n,res,truth,ans,tot,plans,img,film))
print()
for r in rows: print("  %s %s: %s" % (r[0], r[1], r[-1][:150]))
for p in ("off","on"):
    rs=[r for r in rows if r[0]==p]
    print("live view %s: %d of %d right" % (p, sum(1 for r in rs if r[2]=="RIGHT"), len(rs)))
PY
restore_and_restart
finish
