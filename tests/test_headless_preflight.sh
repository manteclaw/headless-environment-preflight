#!/bin/bash
# Tests for headless_preflight.sh.
# Every detection branch is exercised by manipulating the probe's
# environment. Cases that need a TTY on stdin run under `script` (pty);
# cases that need no TTY get stdin from /dev/null. The container branch
# is driven through HEADLESS_PREFLIGHT_DOCKERENV so no real /.dockerenv
# is required (or can interfere).
set -u
cd "$(dirname "$0")/.."
LIB="$PWD/headless_preflight.sh"
PROBE="$PWD/tests/probe.sh"
TMPD="$(mktemp -d)"
trap 'rm -rf "$TMPD"' EXIT
NO_MARKER="$TMPD/no-dockerenv"      # deliberately never created
MARKER="$TMPD/dockerenv"; : > "$MARKER"

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); printf 'ok   %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); printf 'FAIL %s\n' "$1"; }
expect_contains() { # name haystack needle
  case "$2" in *"$3"*) ok "$1" ;; *) bad "$1 (missing: $3; got: $2)" ;; esac
}
expect_not_contains() { # name haystack needle
  case "$2" in *"$3"*) bad "$1 (unexpected: $3; got: $2)" ;; *) ok "$1" ;; esac
}
expect_first_line() { # name output expected
  local first; first="$(printf '%s\n' "$2" | head -n1)"
  if [ "$first" = "$3" ]; then ok "$1"; else bad "$1 (first line '$first' != '$3')"; fi
}

# Run the probe with stdin NOT a tty. Args: env assignments.
run_notty() {
  env -i PATH="$PATH" HEADLESS_PREFLIGHT_DOCKERENV="$NO_MARKER" "$@" \
    bash "$PROBE" </dev/null 2>&1 | tr -d '\r'
}
# Run the probe with stdin attached to a pty. Args: env assignments.
run_tty() {
  script -qec "env -i PATH=$PATH HEADLESS_PREFLIGHT_DOCKERENV=$NO_MARKER $* bash $PROBE" \
    /dev/null </dev/null 2>&1 | tr -d '\r'
}
# Same, with the Darwin uname stub.
run_tty_darwin() {
  script -qec "env -i PATH=$PATH HEADLESS_PREFLIGHT_DOCKERENV=$NO_MARKER $* bash $PROBE --darwin" \
    /dev/null </dev/null 2>&1 | tr -d '\r'
}

# --- interactive baselines -------------------------------------------------
out="$(run_tty DISPLAY=:0)"
expect_first_line "tty + DISPLAY is interactive" "$out" "INTERACTIVE"
expect_contains "tty + DISPLAY has no reasons" "$out" "reasons="

out="$(run_tty WAYLAND_DISPLAY=wayland-1)"
expect_first_line "tty + WAYLAND_DISPLAY is interactive" "$out" "INTERACTIVE"

# --- no-display -------------------------------------------------------------
out="$(run_tty)"
expect_first_line "tty, no display is headless" "$out" "HEADLESS"
expect_contains "no-display reason fires" "$out" "no-display"

# --- no-tty -----------------------------------------------------------------
out="$(run_notty DISPLAY=:0)"
expect_first_line "DISPLAY, no tty is headless" "$out" "HEADLESS"
expect_contains "no-tty reason fires" "$out" "no-tty"
expect_not_contains "no-tty case has no other reason" "$out" "no-display"

# --- container ---------------------------------------------------------------
out="$(script -qec "env -i PATH=$PATH HEADLESS_PREFLIGHT_DOCKERENV=$MARKER DISPLAY=:0 bash $PROBE" /dev/null </dev/null 2>&1 | tr -d '\r')"
expect_first_line "container marker is headless" "$out" "HEADLESS"
expect_contains "container reason fires" "$out" "container"

# --- CI ----------------------------------------------------------------------
out="$(run_tty DISPLAY=:0 CI=true)"
expect_first_line "CI=true is headless" "$out" "HEADLESS"
expect_contains "ci reason fires" "$out" "ci"

# --- SSH ---------------------------------------------------------------------
out="$(run_tty SSH_CONNECTION=client:1)"
expect_first_line "SSH without display is headless" "$out" "HEADLESS"
expect_contains "ssh-session reason fires" "$out" "ssh-session"

out="$(run_tty SSH_CONNECTION=client:1 DISPLAY=localhost:10.0)"
expect_first_line "SSH with forwarded DISPLAY passes (heuristic)" "$out" "INTERACTIVE"

# --- macOS / launchd ---------------------------------------------------------
out="$(run_tty_darwin XPC_SERVICE_NAME=com.example.agent)"
expect_first_line "launchd agent is headless" "$out" "HEADLESS"
expect_contains "launchd-agent reason fires" "$out" "launchd-agent"

out="$(run_tty_darwin XPC_SERVICE_NAME=0)"
expect_first_line "macOS Aqua login session is interactive" "$out" "INTERACTIVE"

out="$(run_tty_darwin TERM_PROGRAM=Apple_Terminal)"
expect_first_line "macOS GUI terminal is interactive" "$out" "INTERACTIVE"

# --- --json verdict mode ------------------------------------------------------
out="$(env -i PATH="$PATH" HEADLESS_PREFLIGHT_DOCKERENV="$NO_MARKER" bash "$LIB" --json </dev/null)"
json_check="$(printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["headless"] is True and d["verdict"] == "HEADLESS", d
assert "no-display" in d["reasons"] and "no-tty" in d["reasons"], d
print("json-ok")' 2>&1)"
expect_contains "--json headless verdict is valid" "$json_check" "json-ok"

out="$(script -qec "env -i PATH=$PATH HEADLESS_PREFLIGHT_DOCKERENV=$NO_MARKER DISPLAY=:0 bash $LIB --json" /dev/null </dev/null 2>&1 | tr -d '\r')"
json_check="$(printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["headless"] is False and d["verdict"] == "INTERACTIVE", d
assert d["reasons"] == [], d
print("json-ok")' 2>&1)"
expect_contains "--json interactive verdict is valid" "$json_check" "json-ok"

# --- standalone plain mode ----------------------------------------------------
out="$(env -i PATH="$PATH" HEADLESS_PREFLIGHT_DOCKERENV="$NO_MARKER" bash "$LIB" </dev/null)"
expect_first_line "standalone prints HEADLESS when headless" "$out" "HEADLESS"

# --- abort_if_headless ---------------------------------------------------------
out="$(env -i PATH="$PATH" HEADLESS_PREFLIGHT_DOCKERENV="$NO_MARKER" \
  bash -c 'source "$1"; abort_if_headless; echo SURVIVED' _ "$LIB" </dev/null 2>&1)"
rc_was=0
env -i PATH="$PATH" HEADLESS_PREFLIGHT_DOCKERENV="$NO_MARKER" \
  bash -c 'source "$1"; abort_if_headless' _ "$LIB" </dev/null >/dev/null 2>&1 || rc_was=$?
expect_contains "abort prints the BLOCKED contract line" "$out" \
  "BLOCKED: Interactive flow required (browser/auth/TUI). Environment is headless."
expect_not_contains "abort does not reach code after the gate" "$out" "SURVIVED"
if [ "$rc_was" -eq 1 ]; then ok "abort exits 1"; else bad "abort exits 1 (got $rc_was)"; fi

out="$(script -qec "env -i PATH=$PATH HEADLESS_PREFLIGHT_DOCKERENV=$NO_MARKER DISPLAY=:0 bash -c 'source $LIB; abort_if_headless; echo SURVIVED'" /dev/null </dev/null 2>&1 | tr -d '\r')"
expect_contains "gate passes silently when interactive" "$out" "SURVIVED"
expect_not_contains "no BLOCKED line when interactive" "$out" "BLOCKED"

echo
echo "passed: $PASS, failed: $FAIL"
[ "$FAIL" -eq 0 ]
