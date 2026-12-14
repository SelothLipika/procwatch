#!/usr/bin/env bash
#
# test_procwatch.sh - checks that procwatch.sh detects crashes, restarts
# processes, notices an unhealthy one, waits for a slow start, and stops
# after the restart limit. Uses a copy of the sleep program, so it needs
# no other software.
#
# Usage: tests/test_procwatch.sh

set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
NAME="pwtest_$$"
# Building a tiny program that just sleeps. Copying /bin/sleep does not
# work on macOS, which kills copied system programs, so one is compiled.
cat > "$WORK/$NAME.c" << 'CSRC'
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char *argv[])
{
    sleep(argc > 1 ? (unsigned)atoi(argv[1]) : 1);
    return 0;
}
CSRC
if ! cc -o "$WORK/$NAME" "$WORK/$NAME.c"; then
    echo "test_procwatch: cannot compile the helper program" >&2
    rm -rf "$WORK"
    exit 1
fi

# Running the program once first. The first start of a new program can be
# slow on macOS, and this keeps that delay out of the checks below.
"$WORK/$NAME" 0

export PROCWATCH_LOG="$WORK/test.log"
export PROCWATCH_STATE="$WORK/state"

total=0
failures=0

# Reporting one check. $1 is the description, the rest is the condition.
check() {
    local what="$1"
    shift
    total=$((total + 1))
    if "$@"; then
        echo "ok:   $what"
    else
        echo "FAIL: $what"
        failures=$((failures + 1))
    fi
}

log_has() { grep -q "$1" "$PROCWATCH_LOG"; }
last_log_has() { tail -n 1 "$PROCWATCH_LOG" | grep -q "$1"; }

# True when a live (not zombie) process with the test name exists.
running() {
    local p st
    for p in $(pgrep -x "$NAME"); do
        st=$(ps -o stat= -p "$p" 2> /dev/null)
        [[ "$st" == Z* ]] || return 0
    done
    return 1
}

cleanup() {
    # When a check failed, show what the watcher logged to help find why.
    if (( failures > 0 )) && [[ -f "$PROCWATCH_LOG" ]]; then
        echo "--- watcher log ---"
        cat "$PROCWATCH_LOG"
    fi
    pkill -x "$NAME" 2> /dev/null
    rm -rf "$WORK"
}
trap cleanup EXIT

# Writing a config for the test process and running one watcher pass.
# $1 = start command, $2 = health check command
watch_once() {
    printf '%s|%s|%s\n' "$NAME" "$1" "$2" > "$WORK/test.conf"
    "$ROOT/procwatch.sh" "$WORK/test.conf" > /dev/null 2>&1
}

pkill -x "$NAME" 2> /dev/null

# 1. A process that is not running is detected and restarted.
watch_once "$WORK/$NAME 300" "true"
check "missing process is logged as DOWN" log_has "$NAME: DOWN"
check "missing process is restarted" running

# 2. A healthy process is left alone.
lines_before=$(wc -l < "$PROCWATCH_LOG")
watch_once "$WORK/$NAME 300" "true"
check "healthy process is not restarted" test "$(wc -l < "$PROCWATCH_LOG")" -eq "$lines_before"

# 3. A process killed with SIGKILL is restarted.
pkill -9 -x "$NAME"
sleep 0.5
watch_once "$WORK/$NAME 300" "true"
check "killed process is restarted" running

# 4. A running process whose health check fails is replaced.
watch_once "$WORK/$NAME 300" "false"
check "failed health check is logged as UNHEALTHY" log_has "$NAME: UNHEALTHY"
check "unhealthy process is running again" running

# 5. A program that starts slowly is still recognized as back up.
pkill -x "$NAME"
sleep 0.5
rm -rf "$PROCWATCH_STATE"
watch_once "sleep 2; exec $WORK/$NAME 300" "true"
check "slow-starting process is logged as back up" last_log_has "back up"
check "slow-starting process is running" running

# 6. A process that never stays up is given up on after 3 restarts.
# The start wait is shortened, because this program never appears.
pkill -x "$NAME"
sleep 0.5
rm -rf "$PROCWATCH_STATE"
export PROCWATCH_START_WAIT=1
for _ in 1 2 3 4; do
    watch_once "true" "true"
done
unset PROCWATCH_START_WAIT
check "restart limit is enforced" log_has "restart limit (3) reached"

# 7. The report counts the events.
report=$("$ROOT/procwatch.sh" --report)
check "report lists the process" grep -q "$NAME" <<< "$report"

echo "$total checks, $failures failed"
[[ "$failures" -eq 0 ]]