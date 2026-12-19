#!/bin/zsh
# Out-of-sight test. Part 1 sends clicks, typing, right-click and drags to a covered test window of
# its own and prints what registered. Part 2 runs two Antdrive tasks on a test page in Safari while a
# scratch TextEdit document is in front and receives typing, then checks that both came out right and
# that the pointer never moved. Nothing is sent, saved or deleted.
# Hands off the mouse and keyboard, about 3 minutes. Log: ~/AntdriveTests/run_background.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_background.log; : > $OUT
need_terminal_access; need_helper_10
say_out "--- Part 1: input sent to a covered test window"
python3 -I $S/probe_background.py 2>&1 | tee -a $OUT
say_out "--- Part 2: Antdrive works in Safari while TextEdit is in front"
cp $PREFS $T/.prefs.before-bg.json; cp ~/.antdrive/macros.json $T/.macros.before-bg.json 2>/dev/null
restore_on_exit $T/.prefs.before-bg.json $T/.macros.before-bg.json
drop_macros blue slider
setprefs late=true ocr=true windowLooks=true live=false outOfSight=true speed=default
restart
TYPED="typing in front while antdrive works behind"
COPIES=0; NOTFRONT=0
: > $T/scratch-typing.txt
ptr() { $S/pointer; }
bgtask() { # $1 task, $2 check command name
  open -a Safari $T/dragdrop.html; sleep 4
  echo "=== $1 | $(date +%T)" >> $OUT; M=$(wc -c < $ALOG)
  python3 -I $S/pilldrive.py "$1" "no,no,no,no" >> $OUT 2>&1 &
  PD=$!
  # Once Antdrive has taken the task (the test's own click into its panel is over): note where the
  # pointer is, put the scratch document in front and type into it the way a person's keyboard would.
  for i in {1..60}; do tail -c +$((M+1)) $ALOG | grep -q '"task"' && break; sleep 0.2; done
  P0=$(ptr)
  open -a TextEdit $T/scratch-typing.txt; sleep 1.0
  # Keep typing in front for as long as the task runs behind, so the two really overlap.
  while kill -0 $PD 2>/dev/null; do
    if lsappinfo info -only name $(lsappinfo front) | grep -q TextEdit; then $S/typekeys "$TYPED "; COPIES=$((COPIES+1)); else NOTFRONT=$((NOTFRONT+1)); fi
    sleep 0.4
  done
  wait $PD
  FRONT=$(lsappinfo info -only name $(lsappinfo front) | sed 's/.*=//')
  P1=$(ptr)
  STAT=$(tail -c +$((M+1)) $ALOG | grep '"stats"' | tail -1 | python3 -I -c 'import sys,json;l=sys.stdin.read().strip();print(json.loads(l)["stats"][:150] if l else "?")')
  say_out "    task: $1"
  say_out "      $STAT"
  say_out "      app in front at the end: $FRONT · pointer before $P0, after $P1 · $([ "$P0" = "$P1" ] && echo 'pointer did not move' || echo 'POINTER MOVED')"
}
bgtask 'Drag the blue box onto the green target'
if ax Safari AXStaticText | grep -q 'Blue box on target: yes'; then say_out "    PASS blue box dragged out of sight"; else say_out "    FAIL blue box ($(ax Safari AXStaticText | grep 'Blue box' | head -1))"; fi
bgtask 'Set the volume slider to 70'
if ax Safari AXStaticText | grep -q 'Slider value: 70'; then say_out "    PASS slider set out of sight"; else say_out "    FAIL slider ($(ax Safari AXStaticText | grep 'Slider value' | head -1))"; fi
DOC=$(osascript -e 'tell application "TextEdit" to get text of (first document whose name is "scratch-typing.txt")' 2>>$OUT)
WANT=$(python3 -I -c "import sys;print((sys.argv[1]+' ')*int(sys.argv[2]),end='')" "$TYPED" $COPIES)
# (compared without regard to capitals: TextEdit capitalises the first word and names as it goes)
if [ $COPIES -gt 0 ] && [ "$(echo "$DOC" | tr -s ' \n' ' ' | sed 's/ *$//' | tr 'A-Z' 'a-z')" = "$(echo "$WANT" | sed 's/ *$//' | tr 'A-Z' 'a-z')" ]; then say_out "    PASS the scratch document got the front typing ($COPIES lines of it), and nothing else"
else say_out "    CHECK the scratch document: expected the phrase $COPIES times, it reads: $(echo $DOC | cut -c1-300)"; fi
[ $NOTFRONT -gt 0 ] && say_out "    NOTE TextEdit was not in front for $NOTFRONT checks (something else took the front)"
osascript -e 'tell application "TextEdit" to close (every document whose name is "scratch-typing.txt") saving no' 2>>$OUT
rm -f $T/scratch-typing.txt
close_test_tabs
restore_and_restart
finish
