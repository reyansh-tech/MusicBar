#!/usr/bin/env bash
# benchmark.sh — Measure real RSS memory, idle CPU, and process count for MusicBar + Waybar

set -euo pipefail

INSTALL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar"

measure_rss_kb() {
    local total=0
    local pids="$1"
    for p in $pids; do
        local rss
        rss="$(awk '/^VmRSS:/ {print $2}' "/proc/$p/status" 2>/dev/null || echo 0)"
        total=$((total + rss))
    done
    echo "$total"
}

measure_cpu_ticks() {
    local total=0
    local pids="$1"
    for p in $pids; do
        local ticks
        ticks="$(awk '{print $14 + $15}' "/proc/$p/stat" 2>/dev/null || echo 0)"
        total=$((total + ticks))
    done
    echo "$total"
}

waybar_pids="$(pgrep -x waybar || true)"
watch_pids="$(pgrep -f "[/]musicbar-watch.sh" || true)"
playerctl_pids="$(pgrep -f "playerctl -a -s -F" || true)"
helper_pids="$(echo "$watch_pids $playerctl_pids" | xargs)"
all_pids="$(echo "$waybar_pids $helper_pids" | xargs)"

echo "=== MusicBar Real Resource Measurement ==="
echo "Timestamp: $(date -Iseconds)"
echo ""
echo "--- Process Table ---"
ps -o pid,ppid,rss,vsz,pcpu,etime,cmd -p "$(echo "$all_pids" | tr ' ' ',')"

wb_kb="$(measure_rss_kb "$waybar_pids")"
mb_kb="$(measure_rss_kb "$helper_pids")"
tot_kb=$((wb_kb + mb_kb))

echo ""
echo "--- Memory Summary (RSS) ---"
awk -v wb="$wb_kb" -v mb="$mb_kb" -v tot="$tot_kb" 'BEGIN {
    printf "Waybar RSS          : %.2f MB (%d KB)\n", wb/1024, wb
    printf "MusicBar Helpers RSS: %.2f MB (%d KB)\n", mb/1024, mb
    printf "Combined Total RSS  : %.2f MB (%d KB)\n", tot/1024, tot
    printf "100 MB Limit Status : %s\n", (tot < 102400 ? "PASS (< 100 MB)" : "EXCEEDED")
}'

echo ""
echo "--- 10-Second Idle CPU Measurement ---"
clk_tck="$(getconf CLK_TCK)"
t_wb_1="$(measure_cpu_ticks "$waybar_pids")"
t_mb_1="$(measure_cpu_ticks "$helper_pids")"
sleep 10
t_wb_2="$(measure_cpu_ticks "$waybar_pids")"
t_mb_2="$(measure_cpu_ticks "$helper_pids")"

awk -v d_wb="$((t_wb_2 - t_wb_1))" -v d_mb="$((t_mb_2 - t_mb_1))" -v hz="$clk_tck" 'BEGIN {
    printf "Waybar CPU (10s window)          : %.2f%%\n", (d_wb / hz / 10.0) * 100
    printf "MusicBar Helpers CPU (10s window): %.2f%%\n", (d_mb / hz / 10.0) * 100
}'

echo ""
echo "--- On-Demand Calendar Popup RSS (only while open) ---"
if [ -n "${WAYLAND_DISPLAY:-}" ]; then
    "$INSTALL_DIR/calendar/musicbar-calendar.py" --toggle --align right &
    cal_pid=$!
    sleep 0.7
    cal_kb="$(measure_rss_kb "$cal_pid")"
    awk -v c="$cal_kb" 'BEGIN {
        printf "Calendar Popup RSS (while open)  : %.2f MB (%d KB)\n", c/1024, c
    }'
    "$INSTALL_DIR/calendar/musicbar-calendar.py" --toggle --align right
    sleep 0.3
    if ! kill -0 "$cal_pid" 2>/dev/null; then
        echo "Calendar Popup RSS (after close) : 0.00 MB (exited cleanly)"
    fi
fi

echo ""
echo "--- Background Process Count ---"
echo "MusicBar persistent helpers: $(echo "$helper_pids" | wc -w) (musicbar-watch.sh + playerctl --follow)"
echo "Total Waybar + MusicBar    : $(echo "$all_pids" | wc -w)"
