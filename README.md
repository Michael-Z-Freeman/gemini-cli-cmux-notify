# gemini-cli-cmux-notify

Hook script that bridges [Gemini CLI](https://github.com/google-gemini/gemini-cli)
notifications into [cmux](https://github.com/manaflow-ai/cmux), so you get pane
rings, tab badges, and (optionally) spoken `say` alerts when Gemini needs your
attention — including over SSH where `cmux hooks gemini install` does not work.

## What this fixes

`cmux hooks gemini install` is a host-side (macOS) command. When you SSH into a
remote machine from cmux and run `gemini` there, the install command isn't
available because the remote `cmuxd-remote` daemon doesn't ship the `hooks`
subcommand.

This repo gives you the equivalent of that integration as a plain shell hook
script that lives in `~/.gemini/hooks/` on the remote machine and is wired into
Gemini's `settings.json` hook configuration.

## How it works

The script is invoked by Gemini CLI on two hook events:

| Gemini event | Matcher          | What you hear                                           |
| ------------ | ---------------- | ------------------------------------------------------- |
| `Notification` | `ToolPermission` | "Gemini permission needed: write_file /path/to/file"    |
| `AfterAgent` | _(none)_         | "Gemini turn complete: \<first 120 chars of response\>" |

When invoked, the script:

1. Reads Gemini's JSON event payload from stdin.
2. Extracts the tool name + file path or shell command (for permission events),
   or the final agent response (for turn-end).
3. Strips markdown markers so Apple `say` reads cleanly.
4. Debounces: if the same notification text was just fired in the last 3
   seconds, it's skipped (Gemini re-emits `Notification` repeatedly while
   waiting for your answer).
5. Sends a `notification.create_for_surface` RPC call to the cmux daemon
   using `$CMUX_SURFACE_ID`. This is the only channel that works reliably from
   inside Gemini's TUI on a remote daemon.
6. Logs the invocation to `/tmp/cmux-notify.log`.

### Why the RPC channel and not OSC sequences?

cmux's [official notification docs](https://cmux.com/docs/notifications) list
OSC 9, OSC 99, and OSC 777 as the standard channels for emitting notifications
from a terminal. **None of them work from inside Gemini CLI's TUI**: Gemini's
React/Ink-based renderer consumes the OSC sequences before they reach cmux.

`cmux rpc notification.create_for_surface` bypasses the terminal stream
entirely and talks directly to the cmux daemon over its local socket, so it
isn't affected by what Gemini's TUI does to the PTY output.

On `cmuxd-remote` 0.64.7 over SSH, that RPC only honors the `title` field —
`subtitle`, `body`, and `message` are silently dropped. So everything we want
spoken or displayed gets packed into the title.

## Install

Assumes you already have:

- cmux installed on macOS, with the SSH workspace already working.
- The `cmux` CLI on the remote machine (auto-installed by cmux when you SSH
  from cmux to a new host; lives at `~/.cmux/bin/cmux`).
- `gemini` CLI installed on the remote machine.
- `python3` on `PATH`.

Then on the remote machine:

```bash
mkdir -p ~/.gemini/hooks
curl -fsSL https://raw.githubusercontent.com/USER/gemini-cli-cmux-notify/main/hooks/cmux-notify.sh \
  -o ~/.gemini/hooks/cmux-notify.sh
chmod +x ~/.gemini/hooks/cmux-notify.sh
```

Then merge the contents of `settings.example.json` into your
`~/.gemini/settings.json` under the `hooks` key. Replace `/home/USER/` with
your actual home directory.

Restart `gemini` and you're done.

## Verify it works

1. Watch the log: `tail -f /tmp/cmux-notify.log`
2. In Gemini, type something that triggers a tool permission prompt (e.g.
   "create a file called test.txt with hello in it").
3. You should see one `FIRED` line per real permission prompt, and one when
   Gemini finishes the turn. `DEBOUNCED` lines mean Gemini fired the event
   multiple times for the same prompt; that's expected.

You can also run the test script to confirm which notification channels work
on your specific cmux/remote setup:

```bash
bash ~/.gemini/hooks/cmux-notify-test.sh
```

It sends one of each: OSC 9, OSC 99, OSC 777, and `cmux notify`. Look at the
cmux notification panel (⌘⇧I) on your Mac to see which ones arrive. On all
setups I've tested, only the `cmux notify` / RPC entries make it through.

## Configuration

Environment variables (set in your shell or in `settings.json` per-hook
command if you want to override):

| Var                     | Default               | Effect                                                  |
| ----------------------- | --------------------- | ------------------------------------------------------- |
| `CMUX_NOTIFY_LOG`       | `/tmp/cmux-notify.log` | Where to write the invocation log.                     |
| `CMUX_NOTIFY_DEBOUNCE`  | `3`                   | Debounce window in seconds.                             |
| `CMUX_NOTIFY_TITLE_MAX` | `180`                 | Max title length (for `say` and the notification text). |

## Limitations / known issues

- **Title-only**: This was tested against `cmuxd-remote` 0.64.7 (Linux/amd64).
  On that daemon, only the `title` field of the RPC is rendered. If a future
  version honors `subtitle`/`body`, the script can be updated to use them. PRs
  welcome.
- **Sanitized env**: Gemini's hook spec says hooks run with a sanitized
  environment. In practice, the cmux env vars (`CMUX_SURFACE_ID`,
  `CMUX_SOCKET_PATH`, etc.) survive because they're set on the parent process
  before `gemini` starts and are inherited. If you ever see notifications go to
  the wrong surface, check that `$CMUX_SURFACE_ID` is set inside the hook
  script's environment — there's a line in the log labelled `surface=`.
- **Linux-only verification**: Written and verified on Linux/amd64. The
  RPC path should work identically on macOS or other UNIX-like remotes; only
  `python3` and `sha1sum`/`shasum` are required beyond standard POSIX tools.

## Files

```
hooks/
  cmux-notify.sh        # Main hook script - install to ~/.gemini/hooks/
  cmux-notify-test.sh   # Standalone test/probe for which protocols work
settings.example.json   # Example Gemini settings.json hooks block to merge
LICENSE                 # MIT
README.md
```

## License

MIT. See [LICENSE](LICENSE).
