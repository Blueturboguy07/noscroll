#!/usr/bin/env bash
# Sign-in smoke test, and a blind-test bug check. This runs the built Simulator app (a test build with
# PUBLIK_TEST_HOOKS) against a fake publik on this runner (fake-publik.py), two times (two cases):
#   1. the gate presses "Sign in with publik" by itself (PUBLIK_TEST_PRESS=sign_in);
#   2. the app shows the fake publik's embedded sign-in page (/embed/claim/<code>?signin=sheet&cb=noscroll://
#      publik-signin-done) in its OWN web view. The page acts like a press on "Continue with Google": it asks the app
#      for the system sign-in sheet three times (publik-signin://oauth?url=…). The app must refuse the first two (a
#      publik page that is not /signin-popup, and another site) and open only publik's /signin-popup page in the
#      sheet (ASWebAuthenticationSession).
#        case "callback" (PUBLIK_SHEET_EPHEMERAL=1: a sheet with no shared sign-in asks no question, so it runs
#          unattended): the sheet shows /signin-popup, which hands the session over and moves to the cb address; that
#          ends the sheet. The embedded page in the app's web view takes the session, links the device and moves to
#          /embed/done.
#        case "cancel" (PUBLIK_SHEET_CANCEL_AFTER=3: the person cancels the sheet after 3 s): nothing else changes;
#          the embedded page is still open in the app's web view, and it then links the device (as a person who then
#          uses the email and password) and moves to /embed/done.
#      The app closes its web view at /embed/done, reads GET /wallet ("claimed") and passes the gate;
#   3. the first onboarding screen prints its layout and the app exits (PUBLIK_LAYOUT_PROBE=1):
#      "noscroll-layout: onboarding view-safe-top=<pt> window-safe-top=<pt> title-y=<pt>".
# Pass, for each case: the fake publik saw the embedded page, the link and /embed/done, all from the app's own web
# view (no "Safari/" user agent), never the site's /claim page and never /not-the-popup; the app refused the two bad
# requests and opened the sheet on /signin-popup; and view-safe-top > 0, window-safe-top > 0,
# title-y >= window-safe-top (blind-test bug: after the sign-in sheet, the first onboarding screen had no safe area,
# its title under the Dynamic Island).
set -euo pipefail
APP="$1"
HERE=$(cd "$(dirname "$0")" && pwd)
PORT=8787

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, os, sys
devices = json.load(sys.stdin)["devices"]
for runtime in sorted(devices, reverse=True):
    if ".iOS-" not in runtime:
        continue
    for d in devices[runtime]:
        if d["name"].startswith(os.environ.get("SIM_PREFIX", "iPhone")):
            print(d["udid"], d["name"])
            sys.exit(0)
sys.exit(1)
')
NAME=${UDID#* }; UDID=${UDID%% *}
echo "Simulator: $NAME"
xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b

OUT=$(mktemp)
LOG=$(mktemp)
SERVER=""
stop_server() { if [ -n "$SERVER" ]; then kill "$SERVER" 2>/dev/null || true; wait "$SERVER" 2>/dev/null || true; SERVER=""; fi; }
start_server() { # a fresh fake publik each time: nobody is signed in
  stop_server
  python3 "$HERE/fake-publik.py" "$PORT" > "$LOG" 2>&1 &
  SERVER=$!
  for _ in $(seq 1 50); do curl -s -o /dev/null "http://127.0.0.1:$PORT/health" && return 0; sleep 0.2; done
  echo "::error::The fake publik did not start."; cat "$LOG"; exit 1
}
trap stop_server EXIT

launch_once() { # a fresh install each time; prints only the layout line. Arguments: extra NAME=value hooks.
  {
    xcrun simctl terminate "$UDID" app.noscroll || true
    xcrun simctl uninstall "$UDID" app.noscroll || true
    xcrun simctl install "$UDID" "$APP"
  } > /dev/null 2>&1
  echo "Installed after $(( $(date +%s) - START )) s." >&2
  : > "$OUT"
  local extra=() kv
  for kv in "$@"; do extra+=("SIMCTL_CHILD_$kv"); done
  env ${extra[@]+"${extra[@]}"} \
  SIMCTL_CHILD_PUBLIK_API_BASE_URL="http://127.0.0.1:$PORT/api/v1" \
  SIMCTL_CHILD_PUBLIK_APP_TOKEN="pat_ci_fake" \
  SIMCTL_CHILD_PUBLIK_TEST_PRESS=sign_in \
  SIMCTL_CHILD_PUBLIK_LAYOUT_PROBE=1 \
  SIMCTL_CHILD_DO_NOT_TRACK=1 \
    perl -e 'alarm 300; exec @ARGV' script -q -t 0 "$OUT" xcrun simctl launch --console-pty "$UDID" app.noscroll < /dev/null > /dev/null 2>&1 &
  local pid=$! line="" i
  # Stop as soon as the line is there: the console of a finished app does not always close at once.
  for i in $(seq 1 300); do
    line=$(grep -a -o 'noscroll-layout: [^[:cntrl:]]*' "$OUT" | head -n 1 || true)
    [ -n "$line" ] && break
    kill -0 "$pid" 2>/dev/null || break
    sleep 1
  done
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  xcrun simctl terminate "$UDID" app.noscroll > /dev/null 2>&1 || true
  [ -n "$line" ] || line=$(grep -a -o 'noscroll-layout: [^[:cntrl:]]*' "$OUT" | head -n 1 || true)
  printf '%s\n' "$line"
}

num() { printf '%s' "$LINE" | sed -n "s/.*$1=\(-\{0,1\}[0-9][0-9]*\).*/\1/p"; }
saw() { grep -q -F -- "$1" "$LOG"; }            # the fake publik's log
said() { grep -a -q -F -- "$1" "$OUT"; }        # the app's own output (test-hook lines)
scrub() { sed -E 's/pk_[A-Za-z0-9]+/pk_.../g; s/n=[0-9a-f]{64}/n=<nonce>/g; s/nonce=[0-9a-f]{64}/nonce=<nonce>/g'; }

FAILED=""
run_case() { # name, hooks...
  local name="$1"; shift
  echo "=== case $name: $* ==="
  START=$(date +%s)
  start_server
  LINE=$(launch_once "$@")
  if [ -z "$LINE" ]; then
    echo "No layout line after $(( $(date +%s) - START )) s. App output:"; cat -v "$OUT" | tail -n 20
    echo "Fake publik:"; scrub < "$LOG" | tail -n 20
    echo "Launching again."
    start_server
    LINE=$(launch_once "$@")
  fi
  stop_server
  echo "${LINE:-no layout line from the app} ($(( $(date +%s) - START )) s)"
  echo "--- the app (sign-in sheet lines) ---"
  grep -a -o 'publik-sheet: [^[:cntrl:]]*' "$OUT" || echo "(none)"
  echo "--- fake publik ---"
  grep -a -E 'embedded|embed/done|OLD claim|WRONG|sign-in window|sign-in sheet|session|still open|"(GET|POST) ' "$LOG" | scrub | tail -n 40 || true

  local fail=""
  VIEW=$(num view-safe-top); WINDOW=$(num window-safe-top); TITLE=$(num title-y)
  if [ -z "$VIEW" ] || [ -z "$WINDOW" ] || [ -z "$TITLE" ]; then
    fail="$fail; the app printed no layout line"
  elif ! { [ "$VIEW" -gt 0 ] && [ "$WINDOW" -gt 0 ] && [ "$TITLE" -ge "$WINDOW" ]; }; then
    fail="$fail; after the sign-in, the first onboarding screen has no safe area (view-safe-top=$VIEW window-safe-top=$WINDOW title-y=$TITLE)"
  fi
  # The sign-in ran inside the app: the embedded page (sheet mode), the link and /embed/done, from the app's own web view.
  saw "embedded sign-in page opened by the app's own web view (sheet mode)" || fail="$fail; the app did not show the embedded sign-in page with signin=sheet in its own web view"
  saw "the embedded page runs in the app's own web view: sheet=yes cb=noscroll://publik-signin-done" || fail="$fail; the embedded page did not get signin=sheet and cb=noscroll://publik-signin-done"
  saw "the embedded page asked for the sign-in sheet (the app's own web view)" || fail="$fail; the embedded page did not ask for the sign-in sheet"
  saw "the embedded page linked this device (the app's own web view)" || fail="$fail; the embedded page did not link the device"
  saw "the sign-in reached /embed/done in the app's own web view" || fail="$fail; the sign-in did not reach /embed/done in the app's web view"
  saw "embedded sign-in page opened by a browser" && fail="$fail; a browser opened the embedded sign-in page"
  saw "/embed/done in a browser" && fail="$fail; a browser opened /embed/done"
  saw "OLD claim page" && fail="$fail; the app opened the site's /claim page"
  # The publik-signin:// requests: two refused, one sheet on publik's /signin-popup page; no other page in the sheet.
  saw "WRONG page" && fail="$fail; a page that is not /signin-popup was opened"
  [ "$(grep -a -c -F 'publik-sheet: refused a request' "$OUT" || true)" -ge 2 ] || fail="$fail; the app did not refuse the two requests that are not publik's /signin-popup page"
  said "publik-sheet: opened http://127.0.0.1:$PORT/signin-popup" || fail="$fail; the app did not open publik's /signin-popup page in the sign-in sheet"
  said "publik-sheet: did not open" && fail="$fail; the sign-in sheet did not start"
  case "$name" in
    callback)
      saw "the sign-in window /signin-popup opened by a browser (Safari user agent) (with the nonce and the cb address)" || fail="$fail; the sheet did not show /signin-popup with the nonce and the cb address"
      saw "the sign-in sheet handed the session over (a browser (Safari user agent))" || fail="$fail; the sheet did not hand the session over"
      said "publik-sheet: ended at noscroll://publik-signin-done" || fail="$fail; the cb address noscroll://publik-signin-done did not end the sheet"
      saw "the embedded page took the session from the sheet (the app's own web view)" || fail="$fail; the embedded page in the app's web view did not take the session"
      ;;
    cancel)
      said "publik-sheet: the test hook cancels the sheet" || fail="$fail; the sheet was not cancelled"
      saw "no session after the sheet; the embedded page is still open in the app's own web view" || fail="$fail; after the cancelled sheet, the embedded page was not still open in the app's web view"
      saw "the sign-in sheet handed the session over" && fail="$fail; a cancelled sheet handed a session over"
      ;;
  esac
  if [ -n "$fail" ]; then
    echo "::error::Case $name${fail}."
    echo "--- app output ---"; cat -v "$OUT" | tail -n 40
    echo "--- fake publik ---"; scrub < "$LOG" | tail -n 60
    FAILED="$FAILED $name"
    return 0
  fi
  echo "OK ($name): Sign in with publik ran inside the app; the page's sign-in sheet request opened only publik's /signin-popup page in the system sign-in sheet; the page, the link and /embed/done came from the app's own web view."
  echo "OK ($name): after the sign-in, the first onboarding screen has its safe area (top $VIEW pt; title at $TITLE pt, window safe area $WINDOW pt)."
}

run_case callback PUBLIK_SHEET_EPHEMERAL=1
run_case cancel PUBLIK_SHEET_CANCEL_AFTER=3
xcrun simctl shutdown "$UDID" || true
rm -f "$OUT" "$LOG"
if [ -n "$FAILED" ]; then echo "::error::Sign-in smoke test failed:$FAILED."; exit 1; fi
echo "OK: both cases passed (callback, cancel)."
