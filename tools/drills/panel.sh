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

# The buttons at the foot, pressed where they stand.
"$BIN" --rehearse "$out" "page general; click 16,-30; click 50,-30" > "$out/log" 2>&1
expect "Settings opens where it was left, and This Mac on the 3D Mac" "$(sed -nE 's/^ +-> Settings opens on //p' "$out/log" | tr '\n' ' ')" "general mac "

# The foot drags from its very edge, from below it and from the grip.
"$BIN" --rehearse "$out" "wait 3; size; drag 180,-1,0,40; size; drag 180,-18,0,40; size; drag 180,-30,0,40; size; wait 1; size; drag 180,-8,0,-900; size; double; size" > "$out/log" 2>&1
tall() { sed -nE 's/^ +-> [0-9]+ x ([0-9]+)$/\1/p' "$out/log" | sed -n "${1}p"; }
grew() { echo $(( $(tall "$2") - $(tall "$1") )); }
expect "a press on the very edge drags" "$(grew 1 2)" 40
expect "so does one on the grip" "$(grew 2 3)" 40
expect "one on the buttons above does not" "$(grew 3 4)" 0
short=$(tall 6); whole=$(tall 7)
expect "a double click shows the whole list again" "$(( whole > short ))" 1

# Large text and twenty rows: the list is taller than the owner may want, and has to give way.
"$BIN" --rehearse "$out" "rows 20; textsize large; wait 3; size; drag 200,-3,0,-150; size; wait 3; size; drag 200,-3,0,60; size; close; open; size; room 1000; drag 200,-3,0,900; size" > "$out/log" 2>&1
expect "a panel full of rows can be made shorter" "$(grew 1 2)" -150
expect "and stays so when readings arrive" "$(grew 2 3)" 0
expect "and taller again" "$(grew 3 4)" 60
expect "it opens at the height it was left at" "$(grew 4 5)" 0
expect "the screen is the only limit" "$(tall 6)" 1000

[ "$fails" -eq 0 ] && echo "PASS" || { echo "$fails FAILED"; exit 1; }
