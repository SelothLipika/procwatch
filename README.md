# procwatch

[![CI](https://github.com/SelothLipika/procwatch/actions/workflows/ci.yml/badge.svg)](https://github.com/SelothLipika/procwatch/actions/workflows/ci.yml)

A small shell script that watches processes, restarts them when they crash or stop responding, and keeps a log you can summarize. It runs on macOS and Linux with plain bash, `pgrep` and `ps`, and needs nothing else installed.

I built it as a learning project to practice process handling, timeouts and testing in shell. It was written to watch the daemon from my [fw-rule-engine](https://github.com/SelothLipika/fw-rule-engine) project, but it works with any process.

## What it checks

For every process in the config file:

1. **Is it running?** If not, it logs a crash and starts it again.
2. **Does it work?** It runs a health-check command (for example `./dpictl ping`) with a 3-second time limit. If the check fails or times out, the process is stopped and restarted.
3. **How much does it use?** It prints the CPU percentage and memory next to each healthy process.

After 3 restarts in a row it gives up, so a program that crashes on startup is not restarted forever. A process seen healthy again clears its counter.

## Usage

```
./procwatch.sh                 # check once
./procwatch.sh -i 5            # check every 5 seconds until Control + C
./procwatch.sh other.conf      # use a different config file
./procwatch.sh --report        # summarize the log and exit
```

## Config file

One process per line, with three fields separated by `|`:

```
# name|start command|health check
dpid|cd ../minidpi && ./dpid|cd ../minidpi && ./dpictl ping
```

- `name` is the process name that `pgrep -x` matches exactly.
- `start command` runs through `bash -c` when a restart is needed.
- `health check` must exit with status 0 within 3 seconds.
- Lines starting with `#` and blank lines are ignored. A line with a missing field is reported and skipped.

## Example

A crash, a frozen process and a program that never starts, as they appear in `procwatch.log`:

```
2026-12-09 23:11:14 dpid: DOWN (process not found)
2026-12-09 23:11:14 dpid: restarting (attempt 1 of 3)
2026-12-09 23:11:15 dpid: back up
2026-12-09 23:11:32 dpid: UNHEALTHY (pid 87529), stopping it
2026-12-09 23:11:33 dpid: restarting (attempt 1 of 3)
2026-12-09 23:11:34 dpid: back up
2026-12-09 23:14:32 flaky: DOWN (process not found)
2026-12-09 23:14:32 flaky: restarting (attempt 1 of 3)
2026-12-09 23:14:34 flaky: restart failed, process not found
2026-12-09 23:14:36 flaky: restart limit (3) reached, giving up
```

And the summary:

```
$ ./procwatch.sh --report
process      crashes  unhealthy  restarts  gave up  last event
flaky              4          0         3        1  2026-12-09 23:14:36
dpid               3          1         4        0  2026-12-09 23:13:42
```

## Settings

| Variable | Default | Meaning |
|----------|---------|---------|
| `PROCWATCH_LOG` | `procwatch.log` | Where events are written |
| `PROCWATCH_STATE` | `.state` | Where restart counters are kept |
| `PROCWATCH_START_WAIT` | `5` | Seconds to wait for a restarted process to appear |

## Tests

```
tests/test_procwatch.sh
```

It compiles a tiny helper program (needs `cc`) and checks ten things: a missing process is detected and restarted, a healthy one is left alone, a process killed with SIGKILL comes back, a failed health check causes a replacement, a slow start is recognized, the restart limit stops the loop, and the report counts the events. It uses its own log and a process name that is different on every run, so it never touches your real log.

## How it works

- Process names are matched with `pgrep -x`. A process that has died but has not been cleaned up yet (a zombie) is ignored, because it would otherwise look alive.
- macOS has no `timeout` command, so the health check runs in the background and is killed after the limit.
- A stopped (frozen) process ignores SIGTERM, so it is continued first and then asked to quit.
- The test compiles its own helper program because macOS kills copies of system programs such as `sleep`.

## Limits

- Processes are found by name only, so two different programs with the same name look like one. On Linux, process names are cut at 15 characters.
- The health-check time limit (3 seconds) and the restart limit (3) are fixed in the script.
- Restarted processes are not supervised like a service manager would: there is no backoff, no resource limits and no automatic start at boot.
- It watches while it is running. Use `-i`, or run it from cron or a similar scheduler.