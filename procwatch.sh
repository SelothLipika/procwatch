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

# Reading the config line by line. IFS='|' splits each line at the bar
# characters into three fields. Blank lines and comments are skipped.
while IFS='|' read -r name start health; do
    [[ -z "$name" || "$name" == \#* ]] && continue
    if is_alive "$name"; then
        echo "$name: alive"
    else
        echo "$name: DOWN"
    fi
done < "$CONF"

