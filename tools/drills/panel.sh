#!/usr/bin/env bash
# Use the panel by keys, out of sight, and check what each step leaves:
# a search is cleared before the panel closes, its foot can be dragged, a closed panel costs nothing even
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

# The foot drags from its very edge, from below it and from the grip.
"$BIN" --rehearse "$out" "wait 3; size; drag 180,-1,0,40; size; drag 180,-18,0,40; size; drag 180,-30,0,40; size; drag 180,-8,0,900; size; drag 180,905,0,-40; size" > "$out/log" 2>&1
tall() { sed -nE 's/^ +-> [0-9]+ x ([0-9]+)$/\1/p' "$out/log" | sed -n "${1}p"; }
grew() { echo $(( $(tall "$2") - $(tall "$1") )); }
expect "a press on the very edge drags" "$(grew 1 2)" 40
expect "so does one on the grip" "$(grew 2 3)" 40
expect "one on the buttons above does not" "$(grew 3 4)" 0
expect "it stops at the tallest" "$(tall 5)" 900
expect "and drags from just below what is seen" "$(grew 5 6)" -40

[ "$fails" -eq 0 ] && echo "PASS" || { echo "$fails FAILED"; exit 1; }
