#!/bin/bash
# Test probe: sources the library and prints the verdict and reason list.
# With --darwin, stubs uname so the macOS branches can run on any OS.
if [ "${1:-}" = "--darwin" ]; then
  uname() { printf 'Darwin\n'; }
fi
source "$(dirname "$0")/../headless_preflight.sh"
if is_headless; then echo "HEADLESS"; else echo "INTERACTIVE"; fi
printf 'reasons=%s\n' "$(headless_reasons | paste -sd, -)"
