# headless-environment-preflight

Fail before the flow, not inside it.

A tiny shell library that detects a non-interactive environment — no display,
no TTY, container, CI, SSH session, launchd agent — and blocks any task that
needs a browser, OAuth, a captcha, or a TUI prompt **before** an agent spends
time discovering the flow can't be completed there.

Built for mixed interactive/headless fleets (local box, VM, CI, cron), where
"just open the browser and sign in" is silently impossible half the time.

## Usage

Source it and gate the interactive step:

```bash
source headless_preflight.sh

abort_if_headless   # prints BLOCKED ... + reasons and exits 1 when headless

# ... browser / OAuth / TUI work is only reached when interactive ...
```

Or test without exiting:

```bash
source headless_preflight.sh
if is_headless; then
  echo "skipping browser task: $(headless_reasons | paste -sd, -)"
else
  run_browser_flow
fi
```

Standalone, for scripts and machine consumers:

```console
$ ./headless_preflight.sh
HEADLESS

$ ./headless_preflight.sh --json
{"headless": true, "verdict": "HEADLESS", "reasons": ["no-display", "no-tty"]}
```

## The checks

`is_headless` returns true if **any** check fires. `headless_reasons` prints
one reason token per fired check, so the block always says why.

| Reason          | Fires when                                                                 | Interactive flow it protects |
|-----------------|----------------------------------------------------------------------------|------------------------------|
| `no-display`    | `DISPLAY` and `WAYLAND_DISPLAY` are both unset (and no macOS Aqua session) | GUI browser, GUI apps        |
| `no-tty`        | stdin is not a TTY (`[ ! -t 0 ]`)                                          | CLI prompts, TUI, sudo asks  |
| `container`     | the container marker file exists (`/.dockerenv` by default)                | anything needing a host GUI  |
| `ci`            | `CI=true`                                                                  | everything interactive       |
| `ssh-session`   | `SSH_CONNECTION` / `SSH_CLIENT` / `SSH_TTY` is set and no display is set   | local browser, local prompts |
| `launchd-agent` | macOS: `XPC_SERVICE_NAME` is a service label (not `0`) and no GUI terminal hosts the process | Aqua GUI, keychain dialogs |

Notes on the platform cases:

- **SSH**: a remote shell with no forwarded display can't open a local
  browser. An SSH session *with* X forwarding sets `DISPLAY` and passes the
  display check — see "Heuristic" below.
- **macOS/launchd**: macOS has no `DISPLAY` in a normal GUI session (Aqua
  doesn't use one), so the display check stands down when an Aqua session is
  detected heuristically: `XPC_SERVICE_NAME` is `0` (the login session) or a
  GUI terminal (`TERM_PROGRAM`) hosts the process. A launchd agent — the
  usual way automation runs on a Mac — gets a service label instead and is
  flagged `launchd-agent`.

## The contract

- `abort_if_headless` prints exactly
  `BLOCKED: Interactive flow required (browser/auth/TUI). Environment is headless.`
  followed by a `Reasons:` line, and exits `1`.
- Standalone mode prints `HEADLESS` or `INTERACTIVE` and exits `0`;
  `--json` prints `{"headless": bool, "verdict": ..., "reasons": [...]}` and
  exits `0`.

## Detection is heuristic

This is stated plainly: **no check here proves an interactive flow is
impossible, and passing every check doesn't prove one will work.**

- A forwarded X session or a pty-allocating runner can make a remote or
  automated environment look interactive to individual checks.
- A container with a mounted X socket, or a CI job with a virtual display
  (Xvfb), can pass checks while still being a bad place for a real sign-in.
- The macOS Aqua/launchd signals are conventions of how processes are
  launched, not guarantees about session state.

The contract is **"block and say why"**, not "prove impossible". The point is
to fail in one second with a named reason instead of failing ten minutes into
a flow that was never going to complete.

## Tests

```console
$ bash tests/test_headless_preflight.sh
```

Each detection branch is exercised by manipulating the probe's environment
(TTY cases run under a pty via `script`; the container case is driven through
`HEADLESS_PREFLIGHT_DOCKERENV`, which can also be used to point the container
check at a different marker file).

## License

MIT
