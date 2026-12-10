#!/usr/bin/env bash
#
# procwatch.sh - watches a list of processes and reports crashes.
#
# Usage: ./procwatch.sh [config-file]
#
# Each config line is: name|start command|health check command

set -u

# Running from the script's own folder, so relative paths in the config
# mean the same thing wherever the script is started from.
cd "$(dirname "$0")" || exit 1

CONF="${1:-watch.conf}"

# Refusing to run without a readable config file.
if [[ ! -r "$CONF" ]]; then
    echo "procwatch: cannot read config '$CONF'" >&2
    exit 1
fi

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

# Reading the config line by line. IFS='|' splits each line at the bar
# characters into three fields. Blank lines and comments are skipped,
# and a line with a missing field is reported and skipped.
while IFS='|' read -r name start health; do
    [[ -z "$name" || "$name" == \#* ]] && continue

    if [[ -z "$start" || -z "$health" ]]; then
        echo "procwatch: skipping bad config line: $name" >&2
        continue
    fi

    pid=$(pgrep -x "$name" | head -n 1)
    if [[ -z "$pid" ]]; then
        echo "$name: DOWN"
    elif run_check "$health" 3; then
        echo "$name: healthy (pid $pid, $(usage_of "$pid"))"
    else
        echo "$name: UNHEALTHY (pid $pid, check failed or timed out)"
    fi
done < "$CONF"

