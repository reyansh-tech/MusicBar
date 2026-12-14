#!/usr/bin/env bash
# uninstall.sh — Cleanly removes MusicBar and restores the previous Waybar config
# Never touches KDE Plasma or restarts the graphical session.

set -euo pipefail

WAYBAR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/waybar"
INSTALL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar"
CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/musicbar"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}/musicbar"

RELOAD_WAYBAR=false
for arg in "$@"; do
    case "$arg" in
        --reload) RELOAD_WAYBAR=true ;;
        -h|--help)
            echo "Usage: $0 [--reload]"
            exit 0
            ;;
    esac
done

echo "==> Uninstalling MusicBar..."

# Stop any running calendar popup
if [ -f "$RUNTIME_DIR/calendar.pid" ]; then
    pid="$(cat "$RUNTIME_DIR/calendar.pid" 2>/dev/null || true)"
    [ -n "$pid" ] && kill "$pid" 2>/dev/null || true
fi

# Restore previous Waybar configuration from recorded backup
if [ -f "$INSTALL_DIR/backup.path" ]; then
    BACKUP_DIR="$(cat "$INSTALL_DIR/backup.path")"
    CFG_NAME="config.jsonc"
    [ -f "$INSTALL_DIR/backup.cfgname" ] && CFG_NAME="$(cat "$INSTALL_DIR/backup.cfgname")"

    if [ -d "$BACKUP_DIR" ]; then
        if [ -f "$BACKUP_DIR/$CFG_NAME" ]; then
            cp -a "$BACKUP_DIR/$CFG_NAME" "$WAYBAR_DIR/$CFG_NAME"
            echo "  [restored] $WAYBAR_DIR/$CFG_NAME from $BACKUP_DIR"
        fi
        if [ -f "$BACKUP_DIR/style.css" ]; then
            cp -a "$BACKUP_DIR/style.css" "$WAYBAR_DIR/style.css"
            echo "  [restored] $WAYBAR_DIR/style.css from $BACKUP_DIR"
        fi
    else
        echo "  [warn] Backup directory $BACKUP_DIR not found; please review $WAYBAR_DIR manually."
    fi
else
    echo "  [info] No backup path recorded; stripping MusicBar CSS import if present."
    if [ -f "$WAYBAR_DIR/style.css" ]; then
        sed -i '/musicbar\/musicbar\.css/d' "$WAYBAR_DIR/style.css"
    fi
fi

# Remove MusicBar-specific files only
rm -rf "$INSTALL_DIR" "$CACHE_DIR" "$RUNTIME_DIR"
echo "  [removed] $INSTALL_DIR, $CACHE_DIR, $RUNTIME_DIR"

if [ "$RELOAD_WAYBAR" = "true" ]; then
    echo "==> Reloading Waybar..."
    if pgrep -x waybar >/dev/null 2>&1; then
        pkill -x waybar || true
        sleep 0.4
    fi
    if [ -n "${SWAYSOCK:-}" ] && command -v swaymsg >/dev/null 2>&1; then
        swaymsg -q exec waybar
    else
        setsid -f waybar >/dev/null 2>&1 </dev/null
    fi
    echo "==> Waybar reloaded."
else
    echo ""
    echo "Uninstall complete! Reload Waybar to apply:"
    echo "  pkill -x waybar; waybar &"
fi
