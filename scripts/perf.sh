#!/bin/zsh
# Performance budgets, measured on the installed app:
#   P1 routing latency    Apple Event handler entry → launcher.open called, p95 < 50 ms over 100 links
#   P2 idle CPU/wakeups   ≤ 0.1 % CPU and ≤ 1 idle wakeup/s over 60 s, after 30 s settling; no polling code
#   P3 memory             phys_footprint < 50 MB at idle and after a 200-link soak; growth ≤ 5 MB
#   P4 cold launch        sender start → router's "launch requested", max < 1 s over 5 cold runs
#
# Links go from the Sender fixture to Recorder A (a rule), so no real browser opens. The config also
# has a few rules of each kind (→ Recorder B): site rules and rules for the Sender and a site, none of
# which cover perf.example, so every decision checks them first, and app rules for other apps. A wrong
# match would send links to B. The user's
# config.json is backed up first and restored on exit, like scripts/e2e-matrix.sh. Prints a
# pass/fail table (also written to build/perf/summary.md) and exits 1 if any budget is missed.
#
# Usage: ./scripts/perf.sh
set -uo pipefail
cd "${0:A:h}/.."
ROOT=$(pwd)
zmodload zsh/datetime

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
ROUTER_ID=com.peakercope.BrowserRouter
ROUTER_APP="$HOME/Applications/Browser Router.app"
CONFIG_DIR="$HOME/Library/Application Support/BrowserRouter"
CONFIG="$CONFIG_DIR/config.json"
BACKUP="$CONFIG_DIR/config.perf-backup.json"
NO_ORIGINAL="$CONFIG_DIR/.perf-no-original-config"
E2E_BACKUP="$CONFIG_DIR/config.e2e-backup.json"
FIX="$ROOT/build/fixtures"
PERF="$ROOT/build/perf"
STREAM="$PERF/performance-stream.log"
A=com.peakercope.e2e.RecorderA
B=com.peakercope.e2e.RecorderB
SENDER_ID=com.peakercope.e2e.Sender
SENDER="$FIX/SenderFixture.app/Contents/MacOS/SenderFixture"
FIXTURE_APPS=("$FIX/RecorderA.app" "$FIX/RecorderB.app" "$FIX/SenderFixture.app")

# Never clobber a backup left by an interrupted run (of this script or the e2e matrix).
if [[ -e $BACKUP || -e $NO_ORIGINAL || -e $E2E_BACKUP ]]; then
  print -u2 "Refusing to run: a backup from a previous run exists in:"
  print -u2 "  $CONFIG_DIR"
  print -u2 "Restore it first:  mv \"$BACKUP\" \"$CONFIG\"   (or the e2e backup; or delete \"$NO_ORIGINAL\")"
  exit 2
fi

pgrep -x BrowserRouter >/dev/null && ROUTER_WAS_RUNNING=1 || ROUTER_WAS_RUNNING=0
mkdir -p "$PERF" "$ROOT/build/e2e"

print "==> Building and installing (scripts/install.sh)"
./scripts/install.sh >"$PERF/install.log" 2>&1 || { print -u2 "install failed; see build/perf/install.log"; exit 1; }

STREAM_PID=""
quit_router() {
  osascript -e "tell application id \"$ROUTER_ID\" to quit" >/dev/null 2>&1
  for _ in {1..20}; do pgrep -x BrowserRouter >/dev/null || break; sleep 0.25; done
  if pgrep -x BrowserRouter >/dev/null; then pkill -x BrowserRouter 2>/dev/null; sleep 0.5; fi
  # The process can be gone before LaunchServices records the exit (about 30 ms). A link sent in that
  # window goes to the dead process and its launch fails, so wait until LaunchServices drops the app.
  for _ in {1..100}; do [[ -z $(lsappinfo find bundleid=$ROUTER_ID) ]] && return 0; sleep 0.05; done
}

cleanup() {
  trap - EXIT INT TERM
  print "==> Cleaning up"
  [[ -n $STREAM_PID ]] && kill $STREAM_PID 2>/dev/null
  pkill -f "$FIX/" 2>/dev/null
  quit_router
  if [[ -e $BACKUP ]]; then
    mv -f "$BACKUP" "$CONFIG" && print "    restored original config.json"
  elif [[ -e $NO_ORIGINAL ]]; then
    rm -f "$CONFIG" "$NO_ORIGINAL" && print "    removed test config (there was no original)"
  fi
  for app in "${FIXTURE_APPS[@]}"; do "$LSREGISTER" -u "$app" >/dev/null 2>&1; done
  if (( ROUTER_WAS_RUNNING )); then open -g "$ROUTER_APP"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p "$CONFIG_DIR" && chmod 700 "$CONFIG_DIR"
if [[ -e $CONFIG ]]; then cp -p "$CONFIG" "$BACKUP"; else : > "$NO_ORIGINAL"; fi
"$LSREGISTER" -f -R "${FIXTURE_APPS[@]}"
quit_router
PERF_RULES="{\"sourceBundleIdentifier\":\"$SENDER_ID\",\"targetBrowserIdentifier\":\"$A\",\"isEnabled\":true}"
for d in meet.google.com google.com example.com docs.example.org localhost; do
  PERF_RULES+=",{\"domain\":\"$d\",\"targetBrowserIdentifier\":\"$B\",\"isEnabled\":true}"
done
for d in mail.google.com github.com docs.example.net; do
  PERF_RULES+=",{\"sourceBundleIdentifier\":\"$SENDER_ID\",\"domain\":\"$d\",\"targetBrowserIdentifier\":\"$B\",\"isEnabled\":true}"
done
for app in com.example.perf.app1 com.example.perf.app2; do
  PERF_RULES+=",{\"sourceBundleIdentifier\":\"$app\",\"targetBrowserIdentifier\":\"$B\",\"isEnabled\":true}"
done
# Notifications off: no permission prompt during automated runs.
print -r -- "{\"schemaVersion\":2,\"routingEnabled\":true,\"fallbackBrowserIdentifier\":\"$B\",\"matchAncestorApplications\":false,\"showNotificationsOnRoutingErrors\":false,\"routingRules\":[$PERF_RULES]}" > "$CONFIG"

typeset -a ROWS
typeset -i FAILED=0
result() { # <metric> <budget> <measured> <ok 0|1>
  local verdict=PASS
  (( $4 )) || { verdict=FAIL; FAILED+=1; }
  ROWS+=("| $1 | $2 | $3 | $verdict |")
  print "    $verdict  $1: $3 (budget $2)"
}

footprint_mb() { # <pid> → phys_footprint in MB with 2 decimals
  local bytes
  bytes=$(footprint -f bytes "$1" 2>/dev/null | grep -m1 -o 'Footprint: [0-9]* B' | grep -o '[0-9]*')
  printf '%.2f' $(( ${bytes:-0} / 1048576.0 ))
}

perf_lines() { local n; n=$(grep -c 'perf kind=' "$STREAM" 2>/dev/null); print -r -- ${n:-0}; }
wait_for_perf_lines() { # <count> <timeout seconds>
  local deadline=$(( EPOCHREALTIME + $2 ))
  while (( $(perf_lines) < $1 && EPOCHREALTIME < deadline )); do sleep 0.25; done
}

# Debug lines are only visible to a live stream (they aren't persisted for `log show`).
: > "$STREAM"
/usr/bin/log stream --level debug --style compact \
  --predicate "subsystem == \"$ROUTER_ID\" AND category == \"performance\"" > "$STREAM" 2>&1 &
STREAM_PID=$!
sleep 2

print "==> Starting Browser Router; settling for 30 s"
open -g "$ROUTER_APP"
for _ in {1..20}; do pgrep -x BrowserRouter >/dev/null && break; sleep 0.25; done
PID=$(pgrep -x BrowserRouter)
[[ -n $PID ]] || { print -u2 "Browser Router did not start"; exit 1; }
sleep 30

print "==> P3 memory at idle"
IDLE_MB=$(footprint_mb $PID)

print "==> P2 idle CPU and wakeups over 60 s"
# IDLEW is cumulative: the difference between the two samples is the count over the 60 s interval.
TOP=("${(@f)$(top -l 2 -s 60 -pid $PID -stats pid,cpu,idlew 2>/dev/null | awk -v p=$PID '$1 == p { print $2, $3 }')}")
CPU=${${TOP[2]:-x x}%% *}
WAKE1=${${TOP[1]:-x x}##* }; WAKE2=${${TOP[2]:-x x}##* }
if [[ $CPU == <->(|.<->) && $WAKE1 == <-> && $WAKE2 == <-> ]]; then
  WAKE_RATE=$(printf '%.2f' $(( (WAKE2 - WAKE1) / 60.0 )))
  result "P2 idle CPU" "≤ 0.1 %" "$CPU %" $(( CPU <= 0.1 ))
  result "P2 idle wakeups" "≤ 1 /s" "$WAKE_RATE /s ($(( WAKE2 - WAKE1 )) in 60 s)" $(( WAKE_RATE <= 1.0 ))
else
  result "P2 idle CPU / wakeups" "≤ 0.1 % / ≤ 1 /s" "could not read top output: ${TOP[*]}" 0
fi
# No timers or polling: the only allowed hit is the 0.25 s watcher debounce, which runs after a file event.
POLLING=$(grep -rnE '\bTimer\b|asyncAfter|while true' Sources --include='*.swift' \
  | grep -v '^Sources/Fixtures/' \
  | grep -v '^Sources/BrowserRouter/Utilities/ConfigurationWatcher.swift:.*asyncAfter(deadline: .now() + 0.25')
result "P2 no polling code" "none" "${POLLING:-none}" $(( ${#POLLING} == 0 ))

print "==> P1 routing latency over 100 links"
BEFORE=$(perf_lines)
"$SENDER" explicit "https://perf.example/p1/{n}?q=1&x=%20y#frag" --repeat 100 >"$PERF/sender-p1.log" 2>&1
wait_for_perf_lines $(( BEFORE + 100 )) 30
P1_VALUES=("${(@f)$(grep 'perf kind=' "$STREAM" | tail -n +$(( BEFORE + 1 )) | head -100 \
  | grep -o 'launch_us=[0-9]*' | cut -d= -f2 | sort -n)}")
P1_VALUES=(${P1_VALUES:#})
if (( ${#P1_VALUES} < 100 )); then
  result "P1 routing latency (p95)" "< 50 ms" "only ${#P1_VALUES} of 100 performance lines arrived" 0
else
  P95=${P1_VALUES[95]}; MEDIAN=${P1_VALUES[50]}; MAX=${P1_VALUES[-1]}
  result "P1 routing latency (p95)" "< 50 ms" \
    "p95 $(printf '%.2f' $(( P95 / 1000.0 ))) ms (median $(printf '%.2f' $(( MEDIAN / 1000.0 ))), max $(printf '%.2f' $(( MAX / 1000.0 ))) ms)" \
    $(( P95 < 50000 ))
fi

print "==> P3 memory after a 200-link soak (100 more links)"
BEFORE=$(perf_lines)
"$SENDER" explicit "https://perf.example/soak/{n}?u=%C3%BC&empty=#f/x?y=1" --repeat 100 >"$PERF/sender-soak.log" 2>&1
wait_for_perf_lines $(( BEFORE + 100 )) 30
sleep 5
SOAK_MB=$(footprint_mb $PID)
GROWTH=$(printf '%.2f' $(( SOAK_MB - IDLE_MB )))
result "P3 footprint at idle" "< 50 MB" "$IDLE_MB MB" $(( IDLE_MB < 50 ))
result "P3 footprint after soak" "< 50 MB" "$SOAK_MB MB" $(( SOAK_MB < 50 ))
result "P3 growth across soak" "≤ 5 MB" "$GROWTH MB" $(( GROWTH <= 5 ))

print "==> P4 cold launch by a link (5 runs)"
typeset -a COLD
for run in {1..5}; do
  quit_router
  BEFORE=$(perf_lines)
  T0=$EPOCHREALTIME
  "$SENDER" explicit "https://perf.example/cold/$run" >>"$PERF/sender-cold.log" 2>&1
  wait_for_perf_lines $(( BEFORE + 1 )) 15
  LINE=$(grep 'perf kind=' "$STREAM" | sed -n "$(( BEFORE + 1 ))p")
  if [[ -z $LINE ]]; then COLD+=(timeout); continue; fi
  STAMP=${LINE[1,23]}                      # "2026-11-21 19:27:37.761"
  strftime -r -s SECS '%Y-%m-%d %H:%M:%S' "${STAMP[1,19]}"
  COLD+=($(printf '%.3f' $(( SECS + 0${STAMP[20,23]} - T0 ))))
done
if [[ ${COLD[(I)timeout]} -gt 0 ]]; then
  result "P4 cold launch (max of 5)" "< 1 s" "no performance line for a run: ${COLD[*]}" 0
else
  MAX_COLD=${${(On)COLD}[1]}
  result "P4 cold launch (max of 5)" "< 1 s" "max ${MAX_COLD} s (runs: ${COLD[*]} s)" $(( MAX_COLD < 1.0 ))
fi

{
  print "| Metric | Budget | Measured | Result |"
  print "|---|---|---|---|"
  print -l -- "${ROWS[@]}"
} > "$PERF/summary.md"
print "\n==> Summary (build/perf/summary.md)"
cat "$PERF/summary.md"
(( FAILED == 0 ))
