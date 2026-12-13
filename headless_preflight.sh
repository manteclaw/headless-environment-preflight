#!/bin/bash
# headless_preflight.sh — detect a non-interactive environment BEFORE starting
# a flow that needs a human at a keyboard (browser, OAuth, captcha, TUI).
#
# Usage as a library:
#   source headless_preflight.sh
#   abort_if_headless            # prints BLOCKED ... and exits 1 when headless
#   if is_headless; then ...; fi # test without exiting
#
# Usage standalone:
#   ./headless_preflight.sh          -> prints HEADLESS or INTERACTIVE, exit 0
#   ./headless_preflight.sh --json   -> prints a JSON verdict object, exit 0
#
# Detection is heuristic — see README.md. The contract is "block and say why",
# not "prove impossible".

# Marker file that indicates a container. Overridable (tests point this at a
# temp file); defaults to the standard docker marker.
HEADLESS_PREFLIGHT_DOCKERENV="${HEADLESS_PREFLIGHT_DOCKERENV:-/.dockerenv}"

_headless_is_macos() {
  [ "$(uname -s 2>/dev/null)" = "Darwin" ]
}

# Echo one reason per line for every check that says "headless".
# No output means the environment looks interactive.
headless_reasons() {
  # Display: X11 / Wayland. On macOS there is no DISPLAY even in a GUI
  # session, so an Aqua heuristic stands in for it (see README).
  if [ -z "$DISPLAY" ] && [ -z "$WAYLAND_DISPLAY" ]; then
    if _headless_is_macos && { [ "$XPC_SERVICE_NAME" = "0" ] || [ -n "$TERM_PROGRAM" ]; }; then
      : # Aqua session heuristic: a GUI session exists despite no DISPLAY.
    else
      echo "no-display"
    fi
  fi
  # TTY on stdin: without one, no interactive prompt can be answered.
  if [ ! -t 0 ]; then
    echo "no-tty"
  fi
  # Container marker file.
  if [ -f "$HEADLESS_PREFLIGHT_DOCKERENV" ]; then
    echo "container"
  fi
  # CI runner.
  if [ "$CI" = "true" ]; then
    echo "ci"
  fi
  # SSH session with no forwarded display: remote shell, no local GUI.
  # (A forwarded X session sets DISPLAY and passes — heuristic, see README.)
  if { [ -n "$SSH_CONNECTION" ] || [ -n "$SSH_CLIENT" ] || [ -n "$SSH_TTY" ]; } \
     && [ -z "$DISPLAY" ] && [ -z "$WAYLAND_DISPLAY" ]; then
    echo "ssh-session"
  fi
  # macOS launchd agent: XPC_SERVICE_NAME is a service label (not "0",
  # which marks the Aqua login session) and no GUI terminal hosts us.
  if _headless_is_macos && [ -n "$XPC_SERVICE_NAME" ] && [ "$XPC_SERVICE_NAME" != "0" ] \
     && [ -z "$TERM_PROGRAM" ]; then
    echo "launchd-agent"
  fi
}

is_headless() {
  [ -n "$(headless_reasons)" ]
}

abort_if_headless() {
  local reasons list
  reasons="$(headless_reasons)"
  if [ -n "$reasons" ]; then
    echo "BLOCKED: Interactive flow required (browser/auth/TUI). Environment is headless."
    list="$(printf '%s' "$reasons" | tr '\n' ' ')"
    echo "Reasons: $list"
    exit 1
  fi
}

# Machine-readable verdict. Reason strings are fixed internal tokens
# (no quotes or backslashes), so no JSON escaping is needed.
headless_verdict_json() {
  local reasons r json_reasons=""
  reasons="$(headless_reasons)"
  if [ -n "$reasons" ]; then
    while IFS= read -r r; do
      [ -n "$json_reasons" ] && json_reasons="$json_reasons, "
      json_reasons="$json_reasons\"$r\""
    done <<EOF
$reasons
EOF
    printf '{"headless": true, "verdict": "HEADLESS", "reasons": [%s]}\n' "$json_reasons"
  else
    printf '{"headless": false, "verdict": "INTERACTIVE", "reasons": []}\n'
  fi
}

# If sourced, the functions are available. If executed, print the verdict.
if [ "${BASH_SOURCE[0]}" = "${0}" ]; then
  case "${1:-}" in
    --json) headless_verdict_json ;;
    *) if is_headless; then echo "HEADLESS"; else echo "INTERACTIVE"; fi ;;
  esac
  exit 0
fi
