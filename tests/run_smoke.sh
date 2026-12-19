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

# Each scenario's own setup. PREFS must not be "{}" unless the scenario is about a first start:
# an empty settings file means a fresh install, which turns file access off.
typeset -A setup
setup=(
  14 'PREFS={"textScale":1.57,"textAsked":true}'   # the one-time repair of a text size that went to 157%
  15 'PERMS=none PREFS={}'                            # a friend's Mac: first start, nothing allowed
  16 'STANDALONE=1'                                   # Tact.app: no Claude app around the page
  22 'PREFS={"speak":false}'                          # a voice switched off before gets switched back on once
  24 'PREFS={"wake":false}'                           # the button's idle states (not listening for "Hey Tact")
)
default_prefs='{"sounds":true}'
# Seconds before a scenario counts as hung. Scenario 10 is the whole self-test, with real waits.
typeset -A limit
limit=(10 300)

scenarios=("$@")
(( $#scenarios )) || scenarios=(default 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25)
bad=0
for sc in $scenarios; do
  envs=(HELPER_VERSION=$helper_version PREFS=$default_prefs)
  [[ $sc != default ]] && envs+=(SCENARIO=$sc)
  [[ -n ${setup[$sc]:-} ]] && envs+=(${(z)setup[$sc]})
  out=$(env $envs perl -e 'alarm shift; exec @ARGV' ${limit[$sc]:-120} node tests/smoke.mjs "$work/index.html" 2>&1); code=$?
  oks=$(print -r -- "$out" | grep -cE '^(ok|PASS) ')
  fails=$(print -r -- "$out" | grep -E '^FAIL|UNHANDLED|TIMEOUT|START-UP FAILED|SyntaxError')
  if [[ $code -ne 0 && $code -ne 1 && -z $fails ]]; then fails="exited with code $code (timed out?)"; fi
  if [[ -n $fails ]]; then
    bad=1; printf 'FAIL  %-8s %3d ok\n' $sc $oks
    print -r -- "$fails" | cut -c1-200 | sed 's/^/        /'
  else
    printf 'pass  %-8s %3d ok\n' $sc $oks
  fi
  [[ -n ${VERBOSE:-} ]] && print -r -- "$out" | grep -E '^(ok|PASS) ' | cut -c1-160 | sed 's/^/        /'
done
exit $bad
