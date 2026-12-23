#!/bin/zsh
# Runs every scenario of tests/smoke.mjs against a copy of app/index.html, each with the setup it
# was written for, and prints one line per scenario. Exit status 1 if any scenario has a FAIL line,
# crashes or times out.
#   tests/run_smoke.sh            all scenarios
#   tests/run_smoke.sh 12 14      only these
#   VERBOSE=1 tests/run_smoke.sh  also print every ok line
set -u
cd "${0:A:h}/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp app/index.html "$work/index.html"   # smoke.mjs writes <page>.smoke.mjs next to the page

# The helper version the page is built for (Protocol.swift), so features gated on it are tested.
helper_version=$(sed -n 's/^let helperVersion = "\(.*\)"/\1/p' antdrive-helper-swift/Sources/AntdriveHelper/Protocol.swift)

# Each scenario's own setup. These were not written down with the tests; they were worked out
# from the tests and the page (what each check needs), not recovered from the original runs. PREFS must not be "{}" unless the scenario is about a first start:
# an empty settings file means a fresh install, which turns file access off.
typeset -A setup
setup=(
  9  'KEY=1 PREFS={"model":"ext:minimax:MiniMax-M4","live":true,"extPictures":true}'  # a model that takes video
  11 'PREFS={"late":true,"ocr":true}'               # long plans + screen reading, so the first task finishes
  13 'MACROS=$MACROS_13'                            # a remembered "Type world into the name box"
  14 'PREFS={"textScale":1.57,"textAsked":true}'   # the one-time repair of a text size that went to 157%
  15 'PERMS=none PREFS={}'                            # a friend's Mac: first start, nothing allowed
  16 'STANDALONE=1'                                   # Tact.app: no Claude app around the page
  17 'MACROS=$MACROS_17'                            # remembered "Open the test wizard" and "Press the continue button"
  18 'PREFS={"late":true,"ocr":true}'               # places learned from words read off the pixels
  21 'PREFS=$PREFS_21'                              # picture statistics saved per page title by an older version
  22 'PREFS={"speak":false}'                          # a voice switched off before gets switched back on once
  24 'PREFS={"wake":false}'                           # the button's idle states (not listening for "Hey Tact")
  5401 'KEY=1 PREFS={"model":"ext:minimax:MiniMax-M4"}'   # a model of the user's own, through the helper
  36 'OVERLAY=unavailable PREFS={"sounds":true,"overlay":true}'  # Tact.app / Tact.exe: the window can't become the floating button
  7101 'HELPER_VERSION=0.16.3-swift APPS=Safari,Chrome,Notes,Calendar,Mail,Music,Finder PREFS={"speak":false}'  # plan while you talk: the Mac helper, some apps
  8301 'HELPER_VERSION=0.16.3-swift PREFS={"speak":false}'  # talk in the room mid-task
  7601 'HELPER_VERSION=0.16.3-swift PREFS={"speak":false} MACROS=$MACROS_7601'  # talking over a task: the Mac helper, a remembered 30-step task
  9301 'LEARNED=$LEARNED_9301'                       # a learned file (~/.antdrive/learned.json) with one good entry and malformed parts (rename with the scenario)
  9971 'APPS_INDEX=$APPS_9971'                         # the helper's index of installed apps, made up (rename with the scenario)
  9972 'PREFS={"sounds":true,"wake":false}'          # the microphone off at start, so Tact can be idle (rename with the scenario)
  9973 'LEARNED=$LEARNED_9973'                       # a learned way in a made-up app (rename with the scenario)
)
# Remembered tasks and older settings, as the page saves them (~/.antdrive/macros.json, prefs.json).
MACROS_13='{"type world into the name box":{"task":"Type world into the name box","app":"Safari","steps":[{"do":{"action":"type","text":"world"}},{"do":{"action":"key","text":"Return"}}],"say":"Typed world."}}'
MACROS_17='{"open the test wizard":{"task":"Open the test wizard","app":"Safari","steps":[{"do":{"action":"left_click","element":"e1"},"el":{"role":"Button","label":"Next"}}],"say":"Opened the wizard."},"press the continue button":{"task":"Press the continue button","app":"Safari","steps":[{"do":{"action":"left_click","element":"e1"},"el":{"role":"Button","label":"Continue"}}],"say":"Pressed Continue."}}'
MACROS_7601='{"do the example routine":{"task":"Do the example routine","app":"Safari","steps":[{"do":{"action":"left_click","element":"e3"},"el":{"role":"Button","label":"Filler 0"}},{"do":{"action":"left_click","element":"e4"},"el":{"role":"Button","label":"Filler 1"}},{"do":{"action":"left_click","element":"e5"},"el":{"role":"Button","label":"Filler 2"}},{"do":{"action":"left_click","element":"e6"},"el":{"role":"Button","label":"Filler 3"}},{"do":{"action":"left_click","element":"e7"},"el":{"role":"Button","label":"Filler 4"}},{"do":{"action":"left_click","element":"e8"},"el":{"role":"Button","label":"Filler 5"}},{"do":{"action":"left_click","element":"e9"},"el":{"role":"Button","label":"Filler 6"}},{"do":{"action":"left_click","element":"e10"},"el":{"role":"Button","label":"Filler 7"}},{"do":{"action":"left_click","element":"e11"},"el":{"role":"Button","label":"Filler 8"}},{"do":{"action":"left_click","element":"e12"},"el":{"role":"Button","label":"Filler 9"}},{"do":{"action":"left_click","element":"e13"},"el":{"role":"Button","label":"Filler 10"}},{"do":{"action":"left_click","element":"e14"},"el":{"role":"Button","label":"Filler 11"}},{"do":{"action":"left_click","element":"e15"},"el":{"role":"Button","label":"Filler 12"}},{"do":{"action":"left_click","element":"e16"},"el":{"role":"Button","label":"Filler 13"}},{"do":{"action":"left_click","element":"e17"},"el":{"role":"Button","label":"Filler 14"}},{"do":{"action":"left_click","element":"e18"},"el":{"role":"Button","label":"Filler 15"}},{"do":{"action":"left_click","element":"e19"},"el":{"role":"Button","label":"Filler 16"}},{"do":{"action":"left_click","element":"e20"},"el":{"role":"Button","label":"Filler 17"}},{"do":{"action":"left_click","element":"e21"},"el":{"role":"Button","label":"Filler 18"}},{"do":{"action":"left_click","element":"e22"},"el":{"role":"Button","label":"Filler 19"}},{"do":{"action":"left_click","element":"e23"},"el":{"role":"Button","label":"Filler 20"}},{"do":{"action":"left_click","element":"e24"},"el":{"role":"Button","label":"Filler 21"}},{"do":{"action":"left_click","element":"e25"},"el":{"role":"Button","label":"Filler 22"}},{"do":{"action":"left_click","element":"e26"},"el":{"role":"Button","label":"Filler 23"}},{"do":{"action":"left_click","element":"e27"},"el":{"role":"Button","label":"Filler 24"}},{"do":{"action":"left_click","element":"e28"},"el":{"role":"Button","label":"Filler 25"}},{"do":{"action":"left_click","element":"e29"},"el":{"role":"Button","label":"Filler 26"}},{"do":{"action":"left_click","element":"e30"},"el":{"role":"Button","label":"Filler 27"}},{"do":{"action":"left_click","element":"e31"},"el":{"role":"Button","label":"Filler 28"}},{"do":{"action":"left_click","element":"e32"},"el":{"role":"Button","label":"Filler 29"}}],"say":"Did the routine."}}'
LEARNED_9301='{"v":1,"apps":{"com.example.kept":{"app":"Example Kept","intents":{"sidebar":{"methods":{"any":{"steps":[{"action":"key","text":"cmd+alt+s","check":"Sidebar"}],"ok":2,"fail":0,"last":"11"},"bad":{"steps":[{"action":"type","text":"x"}],"ok":9}}}}},"com.example.chat":{"app":"Example Chat","intents":"oops","pre":[1,2],"clicks":{"Button":{"ax":"x","n":"lots"},"bad key":{}}},"../elsewhere":{"intents":{}}}}'
APPS_9971='{"cached":false,"ms":40,"apps":[{"name":"Visual Studio Code","names":["Code"],"bundle_id":"com.microsoft.VSCode","version":"1.99.0","categories":["developer-tools"],"types":["js","ts","json","md","public.source-code"],"owns":[],"schemes":["vscode"],"scriptable":false},{"name":"Preview","bundle_id":"com.apple.Preview","version":"11.0","categories":["productivity"],"types":["com.adobe.pdf","public.png","public.image"],"owns":["com.adobe.pdf"],"schemes":[],"scriptable":true},{"name":"Example Reader","bundle_id":"com.example.reader","version":"2.1","categories":[],"types":["pdf"],"owns":[],"schemes":["examplereader"],"scriptable":false},{"name":"Calendar","bundle_id":"com.apple.iCal","version":"15.0","categories":["productivity"],"types":["ics"],"owns":["ics"],"schemes":["webcal"],"scriptable":true},{"name":"Google Chrome","bundle_id":"com.google.Chrome","version":"140.0","categories":[],"types":["public.html","com.adobe.pdf"],"owns":[],"schemes":["http","https"],"scriptable":true},{"name":"System Settings","bundle_id":"com.apple.systempreferences","version":"15.0","categories":[],"types":[],"owns":[],"schemes":[],"scriptable":true},{"name":"Example Sketch","bundle_id":"com.example.sketch","version":"3.0","categories":["graphics-design"],"types":["png"],"owns":[],"schemes":[],"scriptable":false},{"name":"Example Sketchbook","bundle_id":"com.example.sketchbook","version":"1.0","categories":["graphics-design"],"types":[],"owns":[],"schemes":[],"scriptable":false},{"name":"Mail","bundle_id":"com.apple.mail","version":"16.0","categories":["productivity"],"types":["eml"],"owns":["eml"],"schemes":["mailto"],"scriptable":true}]}'
LEARNED_9973='{"v":1,"apps":{"com.example.editor":{"app":"Example Editor","at":1,"intents":{"show outline":{"at":1,"methods":{"key cmd+alt+o":{"steps":[{"action":"key","text":"cmd+alt+o","check":"Outline"}],"risk":"none","ok":3,"fail":0,"last":"111","ms":90,"at":1}}}}}}}'
PREFS_21='{"imgStats":{"Google Chrome: 1518.0 · ETH Perp · Coinbase":{"ask":1,"ok":0},"Google Chrome: 1520.5 · ETH Perp · Coinbase - Google Chrome":{"ask":2,"ok":0}}}'
default_prefs='{"sounds":true}'
# Seconds before a scenario counts as hung. Scenario 10 is the whole self-test, with real waits.
typeset -A limit
limit=(10 300 7101 600 7601 300)

scenarios=("$@")
# Every scenario: the numbers in smoke.mjs and the files in tests/scenarios/ (no list to keep by hand,
# so pull requests that add a scenario don't all change the same line).
if (( ! $#scenarios )); then
  scenarios=(${(f)"$(grep -o 'SCENARIO === "[0-9]*"' tests/smoke.mjs | grep -o '[0-9][0-9]*'; for f in tests/scenarios/*.mjs(N); do print -- ${f:t:r}; done)"})
  scenarios=(default ${(onu)scenarios} 1 3)   # 1 and 3 use the general path at the end of smoke.mjs, with no block of their own
  scenarios=(default ${(onu)${scenarios:#default}})
fi
bad=0
for sc in $scenarios; do
  envs=(HELPER_VERSION=$helper_version PREFS=$default_prefs)
  [[ $sc != default ]] && envs+=(SCENARIO=$sc)
  [[ -n ${setup[$sc]:-} ]] && for kv in ${(z)setup[$sc]}; do envs+=(${(e)kv}); done
  out=$(env $envs perl -e 'alarm shift; exec @ARGV' ${limit[$sc]:-120} node tests/smoke.mjs "$work/index.html" 2>&1); code=$?
  oks=$(print -r -- "$out" | grep -cE '^(ok|PASS) ')
  fails=$(print -r -- "$out" | grep -E '^FAIL|UNHANDLED|TIMEOUT|START-UP FAILED|SyntaxError')
  if [[ $code -ne 0 && -z $fails ]]; then
    fails="exited with code $code$( (( code == 142 )) && print ' (timed out)')"
    fails+=$'\n'$(print -r -- "$out" | tail -3)
  fi
  if [[ -n $fails ]]; then
    bad=1; printf 'FAIL  %-8s %3d ok\n' $sc $oks
    print -r -- "$fails" | cut -c1-200 | sed 's/^/        /'
  elif (( oks == 0 )); then
    printf 'ran   %-8s   no checks (started and finished without an error)\n' $sc
  else
    printf 'pass  %-8s %3d ok\n' $sc $oks
  fi
  [[ -n ${VERBOSE:-} ]] && print -r -- "$out" | grep -E '^(ok|PASS) ' | cut -c1-160 | sed 's/^/        /'
done
exit $bad
