#!/bin/zsh
# Look test: screens Antdrive has to see. Three passes on local test pages:
#   A  as before (whole-screen pictures)
#   B  screen read as text on the Mac + window-only pictures
#   C  B plus live view (a short filmstrip with each look)
# With BENCH=1 it also measures picture size against Claude's reading time ("benchmark looks").
# Nothing is sent or submitted. Hands off the mouse and keyboard, about 5 minutes.
# Log: ~/AntdriveTests/run_looks.log
source ~/AntdriveTests/tools/lib.sh
OUT=$T/run_looks.log; : > $OUT
need_terminal_access; need_helper_10
cp $PREFS $T/.prefs.before-looks.json; cp ~/.antdrive/macros.json $T/.macros.before-looks.json 2>/dev/null
restore_on_exit $T/.prefs.before-looks.json $T/.macros.before-looks.json
rm -f $T/.looks_rows
row() { echo "$PASS|$1|$2|$STATS" >> $T/.looks_rows; say_out "    $1: $2 · ${STATS//|/ · }"; }
for PASS in A B C; do
  say_out "--- Pass $PASS"
  drop_macros counter panel tile circle
  case $PASS in
    A) setprefs late=false ocr=false windowLooks=false live=false outOfSight=false speed=default;;
    B) setprefs late=false ocr=true windowLooks=true live=false outOfSight=false speed=default;;
    C) setprefs late=false ocr=true windowLooks=true live=true outOfSight=false speed=default;;
  esac
  # Forget which pages wanted a picture first, so every pass starts equal.
  python3 -I -c 'import json,os;p=os.path.expanduser("~/.antdrive/prefs.json");d=json.load(open(p));d["imgStats"]={k:v for k,v in d.get("imgStats",{}).items() if "Antdrive" not in k};json.dump(d,open(p,"w"))'
  restart
  open -a Safari $T/canvasui.html; sleep 4
  run 'On the counter panel, press Reset and then press Start'; sleep 7
  TITLE=$(ax Safari AXWindow | grep -o 'Antdrive counter test[^|]*' | head -1)
  if echo "$TITLE" | grep -q 'count 1 · last Start'; then row canvas PASS; else row canvas "FAIL ($TITLE)"; fi
  open -a Safari $T/grid.html; sleep 4
  run 'Move the orange tile to the top-right corner of the grid'
  if ax Safari AXStaticText | grep -q 'row 1, column 5'; then row tile PASS; else row tile "FAIL ($(ax Safari AXStaticText | grep 'Tile at' | head -1))"; fi
  open -a Safari $T/draw.html; sleep 4
  run 'Draw a circle with a line through it on the white canvas'
  if ax Safari AXWindow | grep -q 'line through circle: yes'; then row draw PASS; else row draw "FAIL ($(ax Safari AXWindow | grep -o 'Antdrive drawing test[^|]*' | head -1))"; fi
  if [ $PASS = B ] && [ -n "$BENCH" ]; then  # measured on 18 Dec: size made no difference; BENCH=1 runs it again
    say_out "--- Picture size against reading time (grid page)"
    open -a Safari $T/grid.html; sleep 3
    M=$(wc -c < $ALOG); python3 -I $S/pilldrive.py 'benchmark looks' "no" >> $OUT 2>&1; sleep 2
    tail -c +$((M+1)) $ALOG | python3 -I -c '
import sys,json
for l in sys.stdin:
    try: e=json.loads(l)
    except Exception: continue
    if "bench_looks" in e:
        print("    %-8s | %-10s | %-5s | first step s (two tries)" % ("Picture","Size","KB"))
        rows=e["bench_looks"]; seen={}
        for r in rows: seen.setdefault((r["window"],r["side"]),[]).append(r)
        for (w,s),rs in seen.items():
            print("    %-8s | %-10s | %-5s | %s" % ("window" if w else "screen", "%dx%d"%(rs[0]["width"],rs[0]["height"]), rs[0]["kb"], ", ".join("%.2f"%(r["first_ms"]/1000) if r["first_ms"] else "-" for r in rs)))' | tee -a $OUT
  fi
  close_test_tabs; sleep 1
done
say_out ""
python3 -I - $T/.looks_rows <<'PY' | tee -a $OUT
import sys
print("%-4s | %-6s | %-6s | %-7s | %-5s | %-11s | %-10s | %-14s | %-12s | %-11s | %s" % ("Pass","Task","Result","Total","Plans","Screenshots","Thinking s","First action s","Read as text","Film frames","Reading the pixels"))
for l in open(sys.argv[1]):
    p,k,r,tot,plans,img,model,fa,finds,read,film,reads=(l.rstrip("\n").split("|")+[""]*12)[:12]
    print("%-4s | %-6s | %-6s | %-7s | %-5s | %-11s | %-10s | %-14s | %-12s | %-11s | %s" % (p,k,r[:6],tot,plans,img,model,fa,read,film,reads))
PY
restore_and_restart
finish
