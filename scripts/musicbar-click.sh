#!/usr/bin/env bash
# musicbar-click.sh — Context-aware click handler for custom/musicbar-info
# Plays/pauses when music is active; opens/toggles calendar popup when showing date.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"

state="idle"
[ -r "$RUNTIME_DIR/state" ] && IFS= read -r state < "$RUNTIME_DIR/state"

if [ "$state" = "playing" ] || [ "$state" = "paused" ]; then
    exec "$SCRIPT_DIR/musicbar-control.sh" play-pause
else
    CAL_BIN="$SCRIPT_DIR/../calendar/musicbar-calendar.py"
    [ -x "$CAL_BIN" ] || CAL_BIN="$SCRIPT_DIR/musicbar-calendar.py"
    exec "$CAL_BIN" --toggle --align center
fi
