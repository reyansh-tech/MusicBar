#!/usr/bin/env bash
# musicbar-module.sh — Ultra-fast one-shot renderer for signal-driven Waybar sibling modules
# Usage: musicbar-module.sh {art|prev|play|next}

RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"
mode="${1:-}"

state="idle"
[ -r "$RUNTIME_DIR/state" ] && IFS= read -r state < "$RUNTIME_DIR/state"

case "$mode" in
    art)
        if [ "$state" = "playing" ] || [ "$state" = "paused" ]; then
            art_path=""
            [ -r "$RUNTIME_DIR/art_path" ] && IFS= read -r art_path < "$RUNTIME_DIR/art_path"
            if [ -n "$art_path" ] && [ -s "$art_path" ]; then
                printf '%s\n' "$art_path"
            fi
        fi
        ;;
    prev)
        if [ "$state" = "playing" ] || [ "$state" = "paused" ]; then
            printf '{"text":"󰒮","tooltip":"Previous track","class":"%s"}\n' "$state"
        else
            printf '{"text":"","class":"hidden"}\n'
        fi
        ;;
    play)
        if [ "$state" = "playing" ]; then
            printf '{"text":"󰏤","tooltip":"Pause","class":"playing"}\n'
        elif [ "$state" = "paused" ]; then
            printf '{"text":"󰐊","tooltip":"Play","class":"paused"}\n'
        else
            printf '{"text":"","class":"hidden"}\n'
        fi
        ;;
    next)
        if [ "$state" = "playing" ] || [ "$state" = "paused" ]; then
            printf '{"text":"󰒭","tooltip":"Next track","class":"%s"}\n' "$state"
        else
            printf '{"text":"","class":"hidden"}\n'
        fi
        ;;
esac
