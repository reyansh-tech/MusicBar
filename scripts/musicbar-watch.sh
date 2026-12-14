#!/usr/bin/env bash
# musicbar-watch.sh — Event-driven MPRIS watcher for Waybar custom/musicbar-info
# Maintains 1 lightweight playerctl --follow listener (~0% idle CPU, < 5 MB RSS).
# Outputs Waybar JSON lines to stdout and signals sibling modules via SIGRTMIN+N.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar"
CONFIG_FILE="$CONFIG_DIR/config.env"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"

# Defaults (overridden by config.env)
MUSICBAR_FALLBACK_MODE="auto"
MUSICBAR_DATE_FORMAT="%a, %d %b"
MUSICBAR_MAX_TITLE_LEN=28
MUSICBAR_MAX_ARTIST_LEN=20
MUSICBAR_ALLOW_REMOTE_ART="true"
MUSICBAR_ART_CACHE_MAX=100
MUSICBAR_SIGNAL=8
MUSICBAR_IGNORE_PLAYERS=""
MUSICBAR_PREFERRED_PLAYERS="spotify,mpv,rhythmbox,vlc,firefox,chromium"

[ -f "$CONFIG_FILE" ] && source "$CONFIG_FILE"

mkdir -p "$RUNTIME_DIR"

# Singleton guard: terminate any stale watcher + child playerctl from a previous Waybar instance
WATCH_PID_FILE="$RUNTIME_DIR/watch.pid"
if [ -r "$WATCH_PID_FILE" ]; then
    old_pid="$(cat "$WATCH_PID_FILE" 2>/dev/null || true)"
    if [ -n "$old_pid" ] && [ "$old_pid" != "$$" ] && kill -0 "$old_pid" 2>/dev/null; then
        pkill -TERM -P "$old_pid" 2>/dev/null || true
        kill -TERM "$old_pid" 2>/dev/null || true
    fi
fi
printf '%s\n' "$$" > "$WATCH_PID_FILE"

# Detect if Waybar's existing clock module already displays a date
detect_bar_has_date() {
    local cfg=""
    for candidate in \
        "${XDG_CONFIG_HOME:-$HOME/.config}/waybar/config.jsonc" \
        "${XDG_CONFIG_HOME:-$HOME/.config}/waybar/config"; do
        if [ -f "$candidate" ]; then
            cfg="$candidate"
            break
        fi
    done

    if [ -z "$cfg" ]; then
        return 1
    fi

    # Extract clock format line(s) and check for date specifiers (%a %A %b %B %d %e %m %x %F %D %Y %y)
    if awk '
        /"clock"[[:space:]]*:[[:space:]]*\{/ { in_clock=1; depth=1; next }
        in_clock {
            if ($0 ~ /\{/) depth++
            if ($0 ~ /\}/) depth--
            if ($0 ~ /"format"[[:space:]]*:/) {
                if ($0 ~ /%[aAbBdemxFDYy]/) found=1
            }
            if (depth <= 0) in_clock=0
        }
        END { exit(found ? 0 : 1) }
    ' "$cfg" 2>/dev/null; then
        return 0
    fi
    return 1
}

SHOW_DATE_FALLBACK=1
case "$MUSICBAR_FALLBACK_MODE" in
    hidden|none|off)
        SHOW_DATE_FALLBACK=0
        ;;
    date|always)
        SHOW_DATE_FALLBACK=1
        ;;
    auto|*)
        if detect_bar_has_date; then
            SHOW_DATE_FALLBACK=0
        else
            SHOW_DATE_FALLBACK=1
        fi
        ;;
esac

# Pure bash Pango markup escape
escape_pango() {
    local s="$1"
    s="${s//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    printf '%s' "$s"
}

# Pure bash JSON string escape
escape_json() {
    local s="$1"
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    s="${s//$'\n'/\\n}"
    s="${s//$'\r'/}"
    s="${s//$'\t'/ }"
    printf '%s' "$s"
}

truncate_str() {
    local s="$1"
    local max="$2"
    if [ "${#s}" -gt "$max" ]; then
        printf '%s…' "${s:0:$((max - 1))}"
    else
        printf '%s' "$s"
    fi
}

# Compute player preference rank (lower is better)
player_rank() {
    local inst="$1"
    local base="${inst%%.*}"
    local rank=1
    local IFS=','
    for pref in $MUSICBAR_PREFERRED_PLAYERS; do
        if [ "$base" = "$pref" ] || [ "$inst" = "$pref" ]; then
            printf '%d' "$rank"
            return
        fi
        rank=$((rank + 1))
    done
    printf '999'
}

# Select the single best active player across all MPRIS instances
# Outputs: playerInstance<TAB>status<TAB>title<TAB>artist<TAB>artUrl
select_active_player() {
    if ! command -v playerctl >/dev/null 2>&1; then
        return 1
    fi

    local ignore_args=()
    if [ -n "$MUSICBAR_IGNORE_PLAYERS" ]; then
        ignore_args=(-i "$MUSICBAR_IGNORE_PLAYERS")
    fi

    local raw
    raw="$(playerctl -a -s "${ignore_args[@]}" metadata \
        --format $'{{playerInstance}}\t{{status}}\t{{title}}\t{{artist}}\t{{mpris:artUrl}}' 2>/dev/null || true)"

    if [ -z "$raw" ]; then
        return 1
    fi

    local best_playing="" best_playing_rank=9999
    local best_paused="" best_paused_rank=9999
    local inst status title artist art_url rank

    while IFS=$'\t' read -r inst status title artist art_url; do
        [ -z "$inst" ] && continue
        # Trim whitespace from title
        title="${title#"${title%%[![:space:]]*}"}"
        title="${title%"${title##*[![:space:]]}"}"
        [ -z "$title" ] && continue

        rank="$(player_rank "$inst")"

        if [ "$status" = "Playing" ]; then
            if [ "$rank" -lt "$best_playing_rank" ]; then
                best_playing_rank="$rank"
                best_playing="${inst}"$'\t'"${status}"$'\t'"${title}"$'\t'"${artist}"$'\t'"${art_url}"
            fi
        elif [ "$status" = "Paused" ]; then
            if [ "$rank" -lt "$best_paused_rank" ]; then
                best_paused_rank="$rank"
                best_paused="${inst}"$'\t'"${status}"$'\t'"${title}"$'\t'"${artist}"$'\t'"${art_url}"
            fi
        fi
    done <<< "$raw"

    if [ -n "$best_playing" ]; then
        printf '%s\n' "$best_playing"
        return 0
    elif [ -n "$best_paused" ]; then
        printf '%s\n' "$best_paused"
        return 0
    fi
    return 1
}

LAST_OUTPUT=""
LAST_SIG_STATE=""
LAST_ART_URL=""
LAST_ART_PATH=""

write_state_file() {
    local path="$1"
    local val="$2"
    printf '%s' "$val" > "${path}.tmp" && mv -f "${path}.tmp" "$path"
}

signal_waybar() {
    pkill "-RTMIN+${MUSICBAR_SIGNAL}" waybar 2>/dev/null || true
}

emit_update() {
    local selected=""
    selected="$(select_active_player || true)"

    local state="idle"
    local inst="" status="" title="" artist="" art_url="" art_path=""
    local text="" tooltip="" css_class=""

    if [ -n "$selected" ]; then
        IFS=$'\t' read -r inst status title artist art_url <<< "$selected"

        if [ "$status" = "Playing" ]; then
            state="playing"
            css_class="playing"
        else
            state="paused"
            css_class="paused"
        fi

        # Resolve cached album art only when art_url changes
        if [ -n "$art_url" ]; then
            if [ "$art_url" = "$LAST_ART_URL" ] && [ -n "$LAST_ART_PATH" ] && [ -s "$LAST_ART_PATH" ]; then
                art_path="$LAST_ART_PATH"
            else
                art_path="$("$SCRIPT_DIR/musicbar-art.sh" "$art_url" 2>/dev/null || true)"
                LAST_ART_URL="$art_url"
                LAST_ART_PATH="$art_path"
            fi
        else
            LAST_ART_URL=""
            LAST_ART_PATH=""
            art_path=""
        fi

        local t_short a_short t_esc a_esc
        t_short="$(truncate_str "$title" "$MUSICBAR_MAX_TITLE_LEN")"
        t_esc="$(escape_pango "$t_short")"

        # Prefix with subtle music icon only when artwork is unavailable
        local prefix=""
        if [ -z "$art_path" ]; then
            prefix="<span foreground='#D9825B'>󰎈</span> "
        fi

        if [ -n "$artist" ]; then
            a_short="$(truncate_str "$artist" "$MUSICBAR_MAX_ARTIST_LEN")"
            a_esc="$(escape_pango "$a_short")"
            text="${prefix}${t_esc} <span foreground='#AAA3A0'>— ${a_esc}</span>"
            tooltip="$(escape_pango "$title") — $(escape_pango "$artist") (${inst%%.*}, ${status})"
        else
            text="${prefix}${t_esc}"
            tooltip="$(escape_pango "$title") (${inst%%.*}, ${status})"
        fi
    else
        state="idle"
        inst=""
        art_path=""
        LAST_ART_URL=""
        LAST_ART_PATH=""

        if [ "$SHOW_DATE_FALLBACK" -eq 1 ]; then
            local date_str
            date_str="$(date +"$MUSICBAR_DATE_FORMAT")"
            text="$(escape_pango "$date_str")"
            css_class="date"
            tooltip="Click to open calendar"
        else
            text=""
            css_class="hidden"
            tooltip=""
        fi
    fi

    # Persist runtime state for sibling modules & click controls
    write_state_file "$RUNTIME_DIR/state" "$state"
    write_state_file "$RUNTIME_DIR/player" "$inst"
    write_state_file "$RUNTIME_DIR/art_path" "$art_path"

    # Only signal sibling Waybar modules when state or artwork actually changed
    local sig_key="${state}|${art_path}"
    if [ "$sig_key" != "$LAST_SIG_STATE" ]; then
        LAST_SIG_STATE="$sig_key"
        signal_waybar
    fi

    # Emit JSON line to Waybar only when output actually changed
    local json_out
    json_out="$(printf '{"text":"%s","tooltip":"%s","class":"%s"}' \
        "$(escape_json "$text")" \
        "$(escape_json "$tooltip")" \
        "$(escape_json "$css_class")")"

    if [ "$json_out" != "$LAST_OUTPUT" ]; then
        LAST_OUTPUT="$json_out"
        if ! printf '%s\n' "$json_out" 2>/dev/null; then
            exit 0
        fi
    fi
}

cleanup() {
    # Kill child playerctl listener cleanly on exit/Waybar restart
    if [ -n "${FOLLOW_PID:-}" ]; then
        kill "$FOLLOW_PID" 2>/dev/null || true
    fi
    exit 0
}
trap cleanup EXIT INT TERM

# Initial render immediately on startup
emit_update

# Event-driven loop using playerctl --follow on a FIFO (avoids subshell state loss)
FIFO_PATH="$RUNTIME_DIR/watch-$$.fifo"
mkfifo "$FIFO_PATH"
trap 'rm -f "$FIFO_PATH"; cleanup' EXIT INT TERM

while true; do
    if command -v playerctl >/dev/null 2>&1; then
        ignore_args=()
        [ -n "$MUSICBAR_IGNORE_PLAYERS" ] && ignore_args=(-i "$MUSICBAR_IGNORE_PLAYERS")

        playerctl -a -s -F "${ignore_args[@]}" metadata \
            --format '{{playerInstance}}|{{status}}|{{title}}|{{artist}}|{{mpris:artUrl}}' \
            > "$FIFO_PATH" 2>/dev/null &
        FOLLOW_PID=$!

        exec 3< "$FIFO_PATH"
        while true; do
            if IFS= read -r -t 60 _line <&3; then
                emit_update
            else
                rc=$?
                if [ "$rc" -gt 128 ]; then
                    # 60s idle timeout: check date rollover or missed player exit
                    emit_update
                    if ! kill -0 "$FOLLOW_PID" 2>/dev/null; then
                        break
                    fi
                else
                    # EOF: playerctl exited; re-evaluate and restart after brief backoff
                    break
                fi
            fi
        done
        exec 3<&-
        wait "$FOLLOW_PID" 2>/dev/null || true
        FOLLOW_PID=""
        emit_update
        sleep 2
    else
        # Fallback if playerctl is not installed: stay alive cleanly in date mode
        emit_update
        sleep 60
    fi
done
