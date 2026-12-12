#!/bin/zsh
# End-to-end routing matrix through real LaunchServices delivery, without opening real browsers.
#
# Two fixture "browsers" (Recorder A and B) append every URL they receive to build/e2e/recorder-*.log.
# The script writes a test config (Sender/Outer fixtures → Recorder A, fallback → Recorder B), sends
# URLs from real processes, and checks which recorder received each URL byte-for-byte, plus which
# source the router logged. The user's config.json is backed up first and restored on exit.
#
# Usage: ./scripts/e2e-matrix.sh
set -uo pipefail
cd "${0:A:h}/.."
ROOT=$(pwd)

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
ROUTER_ID=com.peakercope.BrowserRouter
ROUTER_APP="$HOME/Applications/Browser Router.app"
CONFIG_DIR="$HOME/Library/Application Support/BrowserRouter"
CONFIG="$CONFIG_DIR/config.json"
BACKUP="$CONFIG_DIR/config.e2e-backup.json"
NO_ORIGINAL="$CONFIG_DIR/.e2e-no-original-config"
FIX="$ROOT/build/fixtures"
E2E="$ROOT/build/e2e"
A=com.peakercope.e2e.RecorderA
B=com.peakercope.e2e.RecorderB
SENDER_ID=com.peakercope.e2e.Sender
OUTER_ID=com.peakercope.e2e.Outer
SENDER="$FIX/SenderFixture.app/Contents/MacOS/SenderFixture"
HELPER="$FIX/OuterFixture.app/Contents/Frameworks/Outer Helper.app/Contents/MacOS/Outer Helper"
FIXTURE_APPS=("$FIX/RecorderA.app" "$FIX/RecorderB.app" "$FIX/SenderFixture.app" "$FIX/OuterFixture.app")

# Never clobber a backup left by an interrupted run.
if [[ -e $BACKUP || -e $NO_ORIGINAL ]]; then
  print -u2 "Refusing to run: a backup from a previous run exists in:"
  print -u2 "  $CONFIG_DIR"
  print -u2 "Restore it first:  mv \"$BACKUP\" \"$CONFIG\"   (or delete \"$NO_ORIGINAL\" if present)"
  exit 2
fi

pgrep -x BrowserRouter >/dev/null && ROUTER_WAS_RUNNING=1 || ROUTER_WAS_RUNNING=0

print "==> Building and installing (scripts/install.sh)"
./scripts/install.sh >"$ROOT/build/e2e-install.log" 2>&1 || { print -u2 "install failed; see build/e2e-install.log"; exit 1; }

quit_router() {
  osascript -e "tell application id \"$ROUTER_ID\" to quit" >/dev/null 2>&1
  for _ in {1..20}; do pgrep -x BrowserRouter >/dev/null || return 0; sleep 0.25; done
  pkill -x BrowserRouter 2>/dev/null
  sleep 0.5
}

cleanup() {
  trap - EXIT INT TERM
  print "==> Cleaning up"
  pkill -f "$FIX/" 2>/dev/null        # senders and recorders started from build/fixtures
  quit_router                          # before restoring, so it can't rewrite the restored file
  if [[ -e $BACKUP ]]; then
    mv -f "$BACKUP" "$CONFIG" && print "    restored original config.json"
  elif [[ -e $NO_ORIGINAL ]]; then
    rm -f "$CONFIG" "$NO_ORIGINAL" && print "    removed test config (there was no original)"
  fi
  rm -f "$CONFIG.e2e.tmp"
  for app in "${FIXTURE_APPS[@]}"; do "$LSREGISTER" -u "$app" >/dev/null 2>&1; done
  print "    unregistered fixtures"
  if (( ROUTER_WAS_RUNNING )); then open -g "$ROUTER_APP"; fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

mkdir -p "$CONFIG_DIR" && chmod 700 "$CONFIG_DIR"
if [[ -e $CONFIG ]]; then cp -p "$CONFIG" "$BACKUP"; else : > "$NO_ORIGINAL"; fi
print "==> Backed up config to $BACKUP"

"$LSREGISTER" -f -R "${FIXTURE_APPS[@]}"
rm -rf "$E2E" && mkdir -p "$E2E"
: > "$E2E/recorder-A.log"; : > "$E2E/recorder-B.log"

rule() { print -rn -- "{\"sourceBundleIdentifier\":\"$1\",\"targetBrowserIdentifier\":\"$2\",\"isEnabled\":${3:-true}}"; }
domain_rule() { print -rn -- "{\"domain\":\"$1\",\"targetBrowserIdentifier\":\"$2\",\"isEnabled\":${3:-true}}"; }
app_domain_rule() { print -rn -- "{\"sourceBundleIdentifier\":\"$1\",\"domain\":\"$2\",\"targetBrowserIdentifier\":\"$3\",\"isEnabled\":${4:-true}}"; }
write_config() { # <routingEnabled> [<rule json>...]   (empty arguments are skipped; notifications off: no permission prompt in automated runs)
  local enabled=$1; shift
  print -r -- "{\"schemaVersion\":2,\"routingEnabled\":$enabled,\"fallbackBrowserIdentifier\":\"$B\",\"matchAncestorApplications\":false,\"showNotificationsOnRoutingErrors\":false,\"routingRules\":[${(j:,:)${@:#}}]}" > "$CONFIG.e2e.tmp"
  mv -f "$CONFIG.e2e.tmp" "$CONFIG"
  sleep 1   # watcher debounce is 0.25 s
}
test_url() { print -rn -- "https://e2e.example/$1?q=1&x=%20y&u=%C3%BC&empty=#frag/x?y=1"; }

typeset -i PASSED=0 FAILED=0 MANUAL=0
RESULTS=()
report() { # <status> <case> <detail>
  RESULTS+=("$(printf '%-7s %-34s %s' "$1" "$2" "$3")")
  print "    $1  $2  $3"
  case $1 in PASS) PASSED+=1 ;; FAIL) FAILED+=1 ;; *) MANUAL+=1 ;; esac
}

received_by() { # <exact line> → prints A, B, AB or nothing
  local who=""
  grep -Fxq -- "$1" "$E2E/recorder-A.log" && who+=A
  grep -Fxq -- "$1" "$E2E/recorder-B.log" && who+=B
  print -rn -- "$who"
}
wait_for() { # <exact line> <expected A|B|none>
  local got="" tries=40
  [[ $2 == none ]] && tries=16
  for _ in {1..$tries}; do
    got=$(received_by "$1")
    [[ -n $got ]] && break
    sleep 0.25
  done
  [[ $2 == none ]] && { [[ -z $got ]] && print -rn none || print -rn "$got"; return; }
  print -rn -- "${got:-none}"
}
logged_source_since() { # <start timestamp> → source bundle ID of the last routing decision
  /usr/bin/log show --start "$1" --predicate "subsystem == \"$ROUTER_ID\" AND category == \"routing\"" --style compact 2>/dev/null \
    | grep -o 'Decision: source=[^ ]*' | tail -1 | sed 's/Decision: source=//'
}

last_decision_since() { # <start timestamp> → the last routing decision line
  /usr/bin/log show --start "$1" --predicate "subsystem == \"$ROUTER_ID\" AND category == \"routing\"" --style compact 2>/dev/null \
    | grep 'Decision: source=' | tail -1
}
logged_reason_since() { # <start timestamp> → reason of the last routing decision
  last_decision_since "$1" | sed -n 's/.* reason=\(.*\) method=.*/\1/p'
}
# An identified source logs its detection method and high confidence.
check_detection() { # <case> <start>
  local fields
  fields=$(last_decision_since "$2" | grep -o 'method=[^ ]* confidence=[^ ]*')
  if [[ $fields == method=* && $fields != method=none* && $fields == *" confidence=high" ]]; then
    report PASS "$1" "$fields"
  else
    report FAIL "$1" "expected method=… confidence=high, got '${fields:-no decision line}'"
  fi
}

check() { # <case> <line> <expected recorder> <expected logged source> <start>
  local got source
  got=$(wait_for "$2" "$3")
  source=$(logged_source_since "$5")
  if [[ $got == "$3" && $source == "$4" ]]; then
    report PASS "$1" "→ $got, source=$source"
  else
    report FAIL "$1" "expected $3/source=$4, got ${got}/source=${source:-none}"
  fi
}
# Like check, plus the logged reason. An empty expected source skips the source check.
check_with_reason() { # <case> <line> <expected recorder> <expected logged source or ""> <expected reason> <start>
  local got source reason
  got=$(wait_for "$2" "$3")
  source=$(logged_source_since "$6")
  reason=$(logged_reason_since "$6")
  if [[ $got == "$3" && ( -z $4 || $source == "$4" ) && $reason == "$5" ]]; then
    report PASS "$1" "→ $got, source=${source:-none}, reason=$reason"
  else
    report FAIL "$1" "expected $3/source=${4:-any}/reason=$5, got ${got}/source=${source:-none}/reason=${reason:-none}"
  fi
}
now() { date '+%Y-%m-%d %H:%M:%S'; }

print "==> Starting Browser Router"
open -g "$ROUTER_APP"
for _ in {1..20}; do pgrep -x BrowserRouter >/dev/null && break; sleep 0.25; done
sleep 1

print "==> Running cases"

# 1. Alive app sender with a rule → A. Also proves query/fragment/percent-escapes survive byte-for-byte.
write_config true "$(rule $SENDER_ID $A)"
U=$(test_url app-sender); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check "alive app sender → A (exact URL)" "$U" A "$SENDER_ID" "$T"; wait $SP
check_detection "alive app sender: detection fields" "$T"

# 2. Helper nested in another app → rule on the outer bundle applies.
write_config true "$(rule $OUTER_ID $A)"
U=$(test_url nested-helper); T=$(now)
"$HELPER" explicit "$U" --linger 4 >/dev/null & SP=$!
check "nested helper → A (outer rule)" "$U" A "$OUTER_ID" "$T"; wait $SP
check_detection "nested helper: detection fields" "$T"

# 3. /usr/bin/open exits before resolution → unknown → fallback.
write_config true "$(rule $SENDER_ID $A)"
U=$(test_url usr-bin-open); T=$(now)
/usr/bin/open -a "$ROUTER_APP" "$U"
check "/usr/bin/open → B (unknown)" "$U" B unknown "$T"

# 4. Rule disabled → fallback.
write_config true "$(rule $SENDER_ID $A false)"
U=$(test_url rule-disabled); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check "rule disabled → B" "$U" B "$SENDER_ID" "$T"; wait $SP

# 5. Routing disabled globally → fallback.
write_config false "$(rule $SENDER_ID $A)"
U=$(test_url routing-disabled); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check "routing disabled → B" "$U" B "$SENDER_ID" "$T"; wait $SP

# 6. Several URLs in one request → all routed to A.
write_config true "$(rule $SENDER_ID $A)"
U1=$(test_url multi-1); U2=$(test_url multi-2); T=$(now)
"$SENDER" explicit "$U1" "$U2" --linger 4 >/dev/null & SP=$!
G1=$(wait_for "$U1" A); G2=$(wait_for "$U2" A); wait $SP
[[ $G1 == A && $G2 == A ]] && report PASS "several URLs → A" "→ $G1,$G2" \
  || report FAIL "several URLs → A" "got $G1,$G2"

# 7. Local HTML file via `open -a` → fallback B. `open` may exit before resolution (unknown source)
#    or be resolved through its parent process, which is ignored by default (the
#    exact source is timing-dependent, so only the recorder and the reason are checked).
HTML="$E2E/page-open-a.html"; print '<html><body>e2e</body></html>' > "$HTML"
T=$(now)
/usr/bin/open -a "$ROUTER_APP" "$HTML"
GOT=$(wait_for "file://$HTML" B); REASON=$(logged_reason_since "$T")
if [[ $GOT == B && ( $REASON == "unknown source"* || $REASON == "parent-process match ignored" ) ]]; then
  report PASS "HTML file via open -a → B" "→ B, reason=$REASON"
else
  report FAIL "HTML file via open -a → B" "expected B/unknown source or parent-process match ignored, got ${GOT}/reason=${REASON:-none}"
fi

# 8. Local HTML file from a live app sender (odoc with 'spid') → same rule as URLs.
HTML2="$E2E/page-from-app.html"; print '<html><body>e2e</body></html>' > "$HTML2"
T=$(now)
"$SENDER" explicit "$HTML2" --linger 4 >/dev/null & SP=$!
check "HTML file from app sender → A" "file://$HTML2" A "$SENDER_ID" "$T"; wait $SP

# 9. Soak: 200 distinct URLs (query, %-escapes, fragment, encoded Unicode), sent one
#    after another by one live sender with a rule → A. All 200 byte-for-byte at A: none lost,
#    none duplicated, none mangled, none at B.
write_config true "$(rule $SENDER_ID $A)"
SOAK_TEMPLATE=$(test_url 'soak-{n}')
SOAK_PREFIX="https://e2e.example/soak-"
for n in {1..200}; do print -r -- "${SOAK_TEMPLATE//\{n\}/$n}"; done | sort > "$E2E/soak-expected.txt"
"$SENDER" explicit "$SOAK_TEMPLATE" --repeat 200 --linger 4 >/dev/null & SP=$!
for _ in {1..240}; do
  (( $(grep -cF -- "$SOAK_PREFIX" "$E2E/recorder-A.log") >= 200 )) && break
  sleep 0.25
done
wait $SP
sleep 1   # anything late or duplicated
grep -F -- "$SOAK_PREFIX" "$E2E/recorder-A.log" | sort > "$E2E/soak-A.txt"
SOAK_COUNT=$(wc -l < "$E2E/soak-A.txt" | tr -d ' ')
SOAK_LOST=$(comm -23 "$E2E/soak-expected.txt" <(sort -u "$E2E/soak-A.txt") | wc -l | tr -d ' ')
SOAK_EXTRA=$(comm -13 "$E2E/soak-expected.txt" <(sort -u "$E2E/soak-A.txt") | wc -l | tr -d ' ')
SOAK_DUP=$(( SOAK_COUNT - $(sort -u "$E2E/soak-A.txt" | wc -l | tr -d ' ') ))
SOAK_B=$(grep -cF -- "$SOAK_PREFIX" "$E2E/recorder-B.log")
if (( SOAK_COUNT == 200 && SOAK_LOST == 0 && SOAK_EXTRA == 0 && SOAK_DUP == 0 && SOAK_B == 0 )); then
  report PASS "soak: 200 URLs → A" "200/200 byte-for-byte, 0 lost, 0 duplicated, 0 at B"
else
  report FAIL "soak: 200 URLs → A" \
    "at A=$SOAK_COUNT lost=$SOAK_LOST mangled=$SOAK_EXTRA duplicated=$SOAK_DUP at B=$SOAK_B"
fi

# Rules with a site for the test host e2e.example (before case 10, which may quit the router).
# E1. Live sender without an app rule + domain rule → A.
write_config true "" "$(domain_rule e2e.example $A)"
U=$(test_url domain-no-app-rule); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E1 domain rule, no app rule → A" "$U" A "$SENDER_ID" "domain rule" "$T"; wait $SP

# E2. App rule → B and domain rule → A: the domain rule wins.
write_config true "$(rule $SENDER_ID $B)" "$(domain_rule e2e.example $A)"
U=$(test_url domain-beats-app-rule); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E2 domain rule beats app rule → A" "$U" A "$SENDER_ID" "domain rule" "$T"; wait $SP

# E3. Short-lived sender (/usr/bin/open exits before resolution) + domain rule → A. Its source is
#     timing-dependent (unknown, or a parent-process match), so only the recorder and reason are checked.
write_config true "$(rule $SENDER_ID $B)" "$(domain_rule e2e.example $A)"
U=$(test_url domain-unknown-sender); T=$(now)
/usr/bin/open -a "$ROUTER_APP" "$U"
check_with_reason "E3 domain rule, unknown sender → A" "$U" A "" "domain rule" "$T"

# E4. Subdomain host + parent-domain rule → A.
write_config true "" "$(domain_rule e2e.example $A)"
U="https://meet.e2e.example/domain-subdomain?q=1&x=%20y&u=%C3%BC&empty=#frag/x?y=1"; T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E4 subdomain + parent rule → A" "$U" A "$SENDER_ID" "domain rule" "$T"; wait $SP

# E5. Disabled domain rule → the app rule (B) applies.
write_config true "$(rule $SENDER_ID $B)" "$(domain_rule e2e.example $A false)"
U=$(test_url domain-rule-disabled); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E5 domain rule disabled → B (app rule)" "$U" B "$SENDER_ID" "rule" "$T"; wait $SP

# E6. Routing off → fallback B, whatever the domain rule.
write_config false "$(rule $SENDER_ID $A)" "$(domain_rule e2e.example $A)"
U=$(test_url domain-routing-off); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E6 routing off → B (fallback)" "$U" B "$SENDER_ID" "routing disabled" "$T"; wait $SP

# Rules for an app and a site. In each case the rule that must lose comes first in the file.
# E7. Site rule → B, then a rule for the sender and the same site → A: the app and site rule wins.
write_config true "$(domain_rule e2e.example $B)" "$(app_domain_rule $SENDER_ID e2e.example $A)"
U=$(test_url app-and-site-beats-site); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E7 app and site beats site → A" "$U" A "$SENDER_ID" "app and domain rule" "$T"; wait $SP

# E8. Rule for the sender and e2e.example → B, then a site rule for the longer meet.e2e.example → A:
#     the longer site wins.
write_config true "$(app_domain_rule $SENDER_ID e2e.example $B)" "$(domain_rule meet.e2e.example $A)"
U="https://meet.e2e.example/longer-site-beats-app-and-site?q=1&x=%20y&u=%C3%BC&empty=#frag/x?y=1"; T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
check_with_reason "E8 longer site beats app and site → A" "$U" A "$SENDER_ID" "domain rule" "$T"; wait $SP

# E9. Rule for the sender and the site → B, then the site rule → A, sent by /usr/bin/open, which exits
#     before resolution: the app and site rule doesn't apply, the site rule does. The source is
#     timing-dependent (unknown, or a parent-process match), so only the recorder and reason are checked.
write_config true "$(app_domain_rule $SENDER_ID e2e.example $B)" "$(domain_rule e2e.example $A)"
U=$(test_url app-and-site-unknown-sender); T=$(now)
/usr/bin/open -a "$ROUTER_APP" "$U"
check_with_reason "E9 app and site, unknown sender → A" "$U" A "" "domain rule" "$T"

# 10. Target not installed → failure prompt; the link must reach neither recorder (never rerouted).
write_config true "$(rule $SENDER_ID com.example.not-installed)"
U=$(test_url target-missing); T=$(now)
"$SENDER" explicit "$U" --linger 4 >/dev/null & SP=$!
GOT=$(wait_for "$U" none); wait $SP
UNAVAILABLE=$(/usr/bin/log show --start "$T" --predicate "subsystem == \"$ROUTER_ID\"" --style compact 2>/dev/null \
  | grep -c 'browserUnavailable intended=com.example.not-installed')
if [[ $GOT == none && $UNAVAILABLE -ge 1 ]]; then
  report PASS "target uninstalled → prompt" "not delivered; browserUnavailable logged"
else
  report FAIL "target uninstalled → prompt" "delivered to '$GOT', unavailable log lines=$UNAVAILABLE"
fi
# Dismiss the alert with Cancel. Needs Accessibility permission for the calling terminal.
if osascript -e 'tell application "System Events" to tell process "BrowserRouter" to click button "Cancel" of window 1' >/dev/null 2>&1; then
  report PASS "alert dismissed with Cancel" "via System Events"
else
  report MANUAL "alert dismissed with Cancel" "no UI-scripting permission; check the alert by hand"
  quit_router; pkill -x BrowserRouter 2>/dev/null
fi

print
print "==> Results ($PASSED passed, $FAILED failed, $MANUAL manual)"
printf '%s\n' "${RESULTS[@]}" | tee "$E2E/results.txt"
(( FAILED == 0 ))
