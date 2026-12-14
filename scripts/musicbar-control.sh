#!/usr/bin/env bash
# musicbar-control.sh — Send MPRIS playback command to the exact active player
# Usage: musicbar-control.sh {previous|play-pause|next}

set -u

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"
action="${1:-}"

case "$action" in
    previous|play-pause|next) ;;
    *) exit 1 ;;
esac

if ! command -v playerctl >/dev/null 2>&1; then
    exit 0
fi

player=""
[ -r "$RUNTIME_DIR/player" ] && IFS= read -r player < "$RUNTIME_DIR/player"

if [ -n "$player" ]; then
    playerctl -p "$player" "$action" 2>/dev/null || playerctl "$action" 2>/dev/null || true
else
    playerctl "$action" 2>/dev/null || true
fi
