#!/usr/bin/env bash
# test-musicbar.sh — Automated functional verification for MusicBar
# Tests: state rendering, art caching, fallback logic, controls, calendar toggle, reload hygiene.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"
PASS=0
FAIL=0

ok()   { printf "  [PASS] %s\n" "$1"; PASS=$((PASS + 1)); }
fail() { printf "  [FAIL] %s\n" "$1"; FAIL=$((FAIL + 1)); }

echo "=== MusicBar Functional Test Suite ==="

# 1. Syntax check all scripts
if bash -n "$REPO_DIR"/scripts/*.sh "$REPO_DIR"/install.sh "$REPO_DIR"/uninstall.sh && \
   python3 -m py_compile "$REPO_DIR/calendar/musicbar-calendar.py"; then
    ok "All shell and Python scripts pass syntax validation"
else
    fail "Syntax validation failed"
fi

# 2. Verify installed files and permissions
if [ -x "$INSTALL_DIR/scripts/musicbar-watch.sh" ] && \
   [ -x "$INSTALL_DIR/scripts/musicbar-module.sh" ] && \
   [ -x "$INSTALL_DIR/scripts/musicbar-art.sh" ] && \
   [ -x "$INSTALL_DIR/scripts/musicbar-control.sh" ] && \
   [ -x "$INSTALL_DIR/scripts/musicbar-click.sh" ] && \
   [ -x "$INSTALL_DIR/calendar/musicbar-calendar.py" ]; then
    ok "All installed scripts exist and are executable"
else
    fail "Missing or non-executable installed scripts"
fi

# 3. Verify Waybar integration & backup
if [ -f "$INSTALL_DIR/backup.path" ] && [ -d "$(cat "$INSTALL_DIR/backup.path")" ]; then
    ok "Pre-MusicBar Waybar backup exists at $(cat "$INSTALL_DIR/backup.path")"
else
    fail "Missing Waybar backup record"
fi

if grep -q "waybar-musicbar.jsonc" "$HOME/.config/waybar/config.jsonc" && \
   grep -q "group/musicbar" "$HOME/.config/waybar/config.jsonc" && \
   grep -q "musicbar.css" "$HOME/.config/waybar/style.css"; then
    ok "Waybar config.jsonc and style.css properly integrate MusicBar"
else
    fail "Waybar integration incomplete"
fi

# 4. Verify single watcher process (no duplicate daemons)
watch_count="$(pgrep -fc "[/]musicbar-watch.sh" || echo 0)"
if [ "$watch_count" -eq 1 ]; then
    ok "Exactly 1 musicbar-watch.sh process running"
else
    fail "Expected 1 musicbar-watch.sh process, found $watch_count"
fi

# 5. Test musicbar-module.sh across all 3 states (playing, paused, idle) using isolated runtime dir
TMP_RT="$(mktemp -d)"
trap 'rm -rf "$TMP_RT"' EXIT
mkdir -p "$TMP_RT/musicbar"

printf 'playing' > "$TMP_RT/musicbar/state"
printf '/tmp/fake.png' > "$TMP_RT/musicbar/art_path"
out_play="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" play)"
out_prev="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" prev)"
out_next="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" next)"
if echo "$out_play" | grep -q '"class":"playing"' && \
   echo "$out_prev" | grep -q '"class":"playing"' && \
   echo "$out_next" | grep -q '"class":"playing"'; then
    ok "Sibling modules render correctly in PLAYING state"
else
    fail "Sibling modules failed in PLAYING state: $out_play"
fi

printf 'paused' > "$TMP_RT/musicbar/state"
out_pause="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" play)"
if echo "$out_pause" | grep -q '"class":"paused"' && echo "$out_pause" | grep -q 'Play'; then
    ok "Sibling play button switches to Play icon in PAUSED state"
else
    fail "Play button did not switch in PAUSED state: $out_pause"
fi

printf 'idle' > "$TMP_RT/musicbar/state"
out_idle_play="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" play)"
out_idle_art="$(XDG_RUNTIME_DIR="$TMP_RT" "$INSTALL_DIR/scripts/musicbar-module.sh" art)"
if echo "$out_idle_play" | grep -q '"class":"hidden"' && [ -z "$out_idle_art" ]; then
    ok "Sibling controls and artwork hide cleanly in IDLE state"
else
    fail "Sibling modules did not hide in IDLE state"
fi

# 6. Test album art caching (local file:// URI, cache hit speed, invalid URL graceful handling)
if command -v magick >/dev/null 2>&1; then
    test_img="$TMP_RT/cover.png"
    magick -size 200x120 xc:#D9825B "$test_img"
    art1="$("$INSTALL_DIR/scripts/musicbar-art.sh" "file://$test_img")"
    t0="$(date +%s%3N)"
    art2="$("$INSTALL_DIR/scripts/musicbar-art.sh" "file://$test_img")"
    t1="$(date +%s%3N)"
    hit_ms=$((t1 - t0))
    if [ -s "$art1" ] && [ "$art1" = "$art2" ]; then
        dims="$(magick identify -format '%wx%h' "$art1")"
        if [ "$dims" = "36x36" ]; then
            ok "Album art resized to 36x36 square & cached (cache hit: ${hit_ms}ms)"
        else
            fail "Unexpected thumbnail dimensions: $dims"
        fi
        rm -f "$art1"
    else
        fail "Album art caching failed"
    fi
fi

bad_art="$("$INSTALL_DIR/scripts/musicbar-art.sh" "file:///nonexistent/missing-art.jpg" || true)"
if [ -z "$bad_art" ]; then
    ok "Missing artwork handled gracefully with empty output (no crash)"
else
    fail "Unexpected output for missing artwork: $bad_art"
fi

# 7. Test calendar popup launch & toggle close (0 persistent processes)
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    "$INSTALL_DIR/calendar/musicbar-calendar.py" --toggle --align right &
    cal_pid=$!
    sleep 0.6
    if kill -0 "$cal_pid" 2>/dev/null; then
        "$INSTALL_DIR/calendar/musicbar-calendar.py" --toggle --align right
        sleep 0.3
        if ! kill -0 "$cal_pid" 2>/dev/null; then
            ok "Calendar popup opens on demand and closes cleanly on toggle (0 MB when closed)"
        else
            kill "$cal_pid" 2>/dev/null || true
            fail "Calendar popup did not exit on --toggle"
        fi
    else
        fail "Calendar popup failed to launch"
    fi
fi

# 8. Verify live MPRIS detection
if [ -r "$RUNTIME_DIR/state" ]; then
    live_state="$(cat "$RUNTIME_DIR/state")"
    live_player="$(cat "$RUNTIME_DIR/player" 2>/dev/null || true)"
    ok "Live runtime state active: state=$live_state player=${live_player:-none}"
else
    fail "Runtime state file missing at $RUNTIME_DIR/state"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
