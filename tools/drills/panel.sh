#!/usr/bin/env bash
# Use the panel by keys, out of sight, and check what each step leaves:
# a search is cleared before the panel closes, a closed panel costs nothing even
# when it was closed before its first reading, and a pinned one outlasts a click.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
drill_require_bin
out=$(mktemp -d); trap 'command rm -rf "$out"' EXIT
fails=0
# The words after the bar on the line for the Nth time this step ran.
state() { sed -nE "s/^$1 +\\| +//p" "$out/log" | sed -n "${2:-1}p"; }
expect() {
    if [[ "$2" == $3 ]]; then echo "  ok   $1"; else echo "  FAIL $1: $2"; fails=$((fails + 1)); fi
}
idle() {
    local used; used=$(sed -nE 's/^ +-> ([0-9.]+)% of a core/\1/p' "$out/log" | sed -n "${2:-1}p")
    if [ -n "$used" ] && awk "BEGIN{exit !($used < 2)}"; then echo "  ok   $1 ($used%)"; else echo "  FAIL $1: ${used:-no figure}%"; fails=$((fails + 1)); fi
}

"$BIN" --rehearse "$out" "key cmd f; type fin; key esc; key esc; key esc; close; cost 5" > "$out/log" 2>&1
expect "typing after Find searches" "$(state 'type fin')" 'open*search "fin"*'
expect "the first Esc clears the search and stays" "$(state 'key esc' 1)" 'open*search ""*'
expect "the second Esc leaves the search and stays" "$(state 'key esc' 2)" 'open*'
expect "the third Esc closes the panel" "$(state 'key esc' 3)" 'CLOSED*'
idle "a closed panel costs nothing"

"$BIN" --rehearse "$out" "blank; close; cost 5" > "$out/log" 2>&1
idle "nor one closed before its first reading"

"$BIN" --rehearse "$out" "pin; clickwindow; pin off; clickwindow" > "$out/log" 2>&1
expect "a pinned panel stays when Settings is clicked" "$(state clickwindow 1)" 'open*'
expect "one that is not pinned closes" "$(state clickwindow 2)" 'CLOSED*'

[ "$fails" -eq 0 ] && echo "PASS" || { echo "$fails FAILED"; exit 1; }
