#!/usr/bin/env bash
#
# procwatch.sh - watches a list of processes and reports crashes.
#
# Usage: ./procwatch.sh [config-file]
#
# Each config line is: name|start command|health check command

set -u

CONF="${1:-watch.conf}"

# Refusing to run without a readable config file.
if [[ ! -r "$CONF" ]]; then
    echo "procwatch: cannot read config '$CONF'" >&2
    exit 1
fi

# Is a process with exactly this name running? pgrep -x matches the
# whole process name, and succeeds when it finds at least one.
is_alive() {
    pgrep -x "$1" > /dev/null
}

# Printing CPU percent and memory in MB for a process id. ps reports
# resident memory (rss) in kilobytes, so it is converted for display.
usage_of() {
    ps -o %cpu=,rss= -p "$1" | awk '{ printf "cpu=%s%% mem=%.1fMB", $1, $2 / 1024 }'
}

# Reading the config line by line. IFS='|' splits each line at the bar
# characters into three fields. Blank lines and comments are skipped.
while IFS='|' read -r name start health; do
    [[ -z "$name" || "$name" == \#* ]] && continue
        pid=$(pgrep -x "$name" | head -n 1)
    if [[ -n "$pid" ]]; then
        echo "$name: alive (pid $pid, $(usage_of "$pid"))"
    else
        echo "$name: DOWN"
    fi
done < "$CONF"

