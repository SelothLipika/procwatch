#!/usr/bin/env bash
#
# procwatch.sh - watches a list of processes, restarts them when they
# fail, and logs what happened.
#
# Usage: ./procwatch.sh [-i seconds] [config-file]
#        ./procwatch.sh --report
#
# With -i the checks repeat every N seconds until stopped with Control + C.
# With --report the log is summarized per process and nothing is checked.
# Each config line is: name|start command|health check command

set -u

# Running from the script's own folder, so relative paths in the config
# mean the same thing wherever the script is started from.
cd "$(dirname "$0")" || exit 1

MODE=watch
if [[ "${1:-}" == "--report" ]]; then
    MODE=report
    shift
fi

INTERVAL=0
if [[ "${1:-}" == "-i" ]]; then
    INTERVAL="${2:-}"
    if ! [[ "$INTERVAL" =~ ^[0-9]+$ ]] || (( INTERVAL < 1 )); then
        echo "procwatch: -i needs a whole number of seconds" >&2
        exit 1
    fi
    shift 2
fi

CONF="${1:-watch.conf}"
LOG="${PROCWATCH_LOG:-procwatch.log}"
STATE="${PROCWATCH_STATE:-.state}"
MAX_RESTARTS=3
START_WAIT="${PROCWATCH_START_WAIT:-5}"

# Refusing to run without a readable config file.
if [[ ! -r "$CONF" ]]; then
    echo "procwatch: cannot read config '$CONF'" >&2
    exit 1
fi

mkdir -p "$STATE"

# Writing one event to the screen and to the log file, with a time.
log() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG"
}

# Summarizing the log: for each process, how many crashes, unhealthy
# episodes, restarts and give-ups, and the time of its last event.
report() {
    if [[ ! -s "$LOG" ]]; then
        echo "procwatch: no events logged yet"
        return
    fi
    awk '
        { name = $3; sub(/:$/, "", name); seen[name] = 1; last[name] = $1 " " $2 }
        $4 == "DOWN"       { down[name]++ }
        $4 == "UNHEALTHY"  { unhealthy[name]++ }
        $4 == "restarting" { restarts[name]++ }
        $4 == "restart" && $5 == "limit" { gaveup[name]++ }
        END {
            printf "%-12s %7s %10s %9s %8s  %s\n", "process", "crashes", "unhealthy", "restarts", "gave up", "last event"
            for (n in seen)
                printf "%-12s %7d %10d %9d %8d  %s\n", n, down[n], unhealthy[n], restarts[n], gaveup[n], last[n]
        }
    ' "$LOG"
}

# Finding the pid of a live process with exactly this name. A process
# that has died but not yet been cleaned up by its parent (a zombie, state
# Z) still shows up in pgrep, so it is skipped. Prints the pid and returns
# 0, or returns 1 when there is none.
find_pid() {
    local p st
    for p in $(pgrep -x "$1"); do
        st=$(ps -o stat= -p "$p" 2> /dev/null)
        [[ "$st" == Z* ]] && continue
        echo "$p"
        return 0
    done
    return 1
}

# Printing CPU percent and memory in MB for a process id. ps reports
# resident memory (rss) in kilobytes, so it is converted for display.
usage_of() {
    ps -o %cpu=,rss= -p "$1" | awk '{ printf "cpu=%s%% mem=%.1fMB", $1, $2 / 1024 }'
}

# Running a health check command with a time limit. The command runs
# in the background; if it has not finished after the limit, it is
# killed and the check counts as failed. Returns 0 only when the
# command finishes in time and succeeds. macOS has no timeout command,
# so this is done by hand.
run_check() {
    local cmd="$1" limit="${2:-3}" pid i
    bash -c "$cmd" > /dev/null 2>&1 &
    pid=$!
    for ((i = 0; i < limit * 10; i++)); do
        if ! kill -0 "$pid" 2> /dev/null; then
            wait "$pid"
            return $?
        fi
        sleep 0.1
    done
    kill "$pid" 2> /dev/null
    wait "$pid" 2> /dev/null
    return 124
}

# Starting a process again. The number of restarts in a row is kept in a
# small file per process, so the limit also holds between separate runs
# of this script. The counter is cleared the next time the process is
# seen healthy.
restart_process() {
    local name="$1" start="$2" count i
    count=$(cat "$STATE/$name.restarts" 2> /dev/null || echo 0)
    if (( count >= MAX_RESTARTS )); then
        log "$name: restart limit ($MAX_RESTARTS) reached, giving up"
        return 1
    fi
    echo $((count + 1)) > "$STATE/$name.restarts"
    log "$name: restarting (attempt $((count + 1)) of $MAX_RESTARTS)"
    nohup bash -c "$start" > /dev/null 2>&1 < /dev/null &

    # Some programs take a moment to start, for example while the system
    # checks a new program on its first run. The check repeats every 0.1
    # seconds for up to START_WAIT seconds before giving up.
    for ((i = 0; i < START_WAIT * 10; i++)); do
        find_pid "$name" > /dev/null && break
        sleep 0.1
    done
    if find_pid "$name" > /dev/null; then
        log "$name: back up"
    else
        log "$name: restart failed, process not found"
    fi
}

# One pass over every process in the config. IFS='|' splits each line at
# the bar characters into three fields. Blank lines and comments are
# skipped, and a line with a missing field is reported and skipped.
check_once() {
    local name start health pid
    while IFS='|' read -r name start health; do
        [[ -z "$name" || "$name" == \#* ]] && continue

        if [[ -z "$start" || -z "$health" ]]; then
            echo "procwatch: skipping bad config line: $name" >&2
            continue
        fi

        pid=$(find_pid "$name")
        if [[ -z "$pid" ]]; then
            log "$name: DOWN (process not found)"
            restart_process "$name" "$start"
        elif run_check "$health" 3; then
            rm -f "$STATE/$name.restarts"
            echo "$name: healthy (pid $pid, $(usage_of "$pid"))"
        else
            # A stopped process ignores SIGTERM until it is continued,
            # so it is continued first and then asked to quit.
            log "$name: UNHEALTHY (pid $pid), stopping it"
            kill -CONT "$pid" 2> /dev/null
            kill "$pid" 2> /dev/null
            sleep 1
            restart_process "$name" "$start"
        fi
    done < "$CONF"
}

if [[ "$MODE" == "report" ]]; then
    report
    exit 0
fi

check_once
while (( INTERVAL > 0 )); do
    sleep "$INTERVAL"
    check_once
done