#!/usr/bin/env bash
# install.sh — Safe, reversible MusicBar installer for Debian 13 + Sway + Waybar
# Never modifies KDE Plasma, never logs out or restarts the graphical session.

set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WAYBAR_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/waybar"
INSTALL_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar"
BACKUP_ROOT="$WAYBAR_DIR/backups"

RELOAD_WAYBAR=false
DRY_RUN=false

for arg in "$@"; do
    case "$arg" in
        --reload) RELOAD_WAYBAR=true ;;
        --dry-run) DRY_RUN=true ;;
        -h|--help)
            cat <<EOF
Usage: $0 [--reload] [--dry-run]

  --reload   Reload Waybar after installing (does not restart Sway or log out)
  --dry-run  Check dependencies and show what would be changed without modifying files
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

echo "==> Checking dependencies..."
MISSING_PKGS=()

check_cmd() {
    local cmd="$1" pkg="$2" required="$3"
    if command -v "$cmd" >/dev/null 2>&1; then
        printf "  [ok] %s (%s)\n" "$cmd" "$(command -v "$cmd")"
    else
        if [ "$required" = "req" ]; then
            printf "  [MISSING] %s (Debian package: %s)\n" "$cmd" "$pkg"
            MISSING_PKGS+=("$pkg")
        else
            printf "  [optional] %s not found (Debian package: %s)\n" "$cmd" "$pkg"
        fi
    fi
}

check_cmd waybar waybar req
check_cmd playerctl playerctl req
check_cmd python3 python3 req
check_cmd curl curl opt
check_cmd magick imagemagick opt

if python3 -c "import gi; gi.require_version('Gtk', '3.0'); from gi.repository import Gtk" 2>/dev/null; then
    echo "  [ok] python3-gi + GTK 3.0"
else
    echo "  [MISSING] python3-gi / gir1.2-gtk-3.0 (required for calendar popup)"
    MISSING_PKGS+=("python3-gi" "gir1.2-gtk-3.0")
fi

if python3 -c "import gi; gi.require_version('GtkLayerShell', '0.1')" 2>/dev/null; then
    echo "  [ok] gir1.2-gtklayershell-0.1 (layer-shell calendar positioning)"
else
    echo "  [optional] gir1.2-gtklayershell-0.1 not installed (using Sway floating fallback)"
fi

if [ "${#MISSING_PKGS[@]}" -gt 0 ]; then
    echo ""
    echo "Missing required Debian packages: ${MISSING_PKGS[*]}"
    if command -v apt-cache >/dev/null 2>&1; then
        echo "Checking Debian package availability:"
        apt-cache policy "${MISSING_PKGS[@]}" 2>/dev/null | grep -E "^[a-z0-9]|Candidate:" || true
    fi
    echo ""
    echo "Install them with:"
    echo "  sudo apt update && sudo apt install -y ${MISSING_PKGS[*]}"
    exit 1
fi

# Locate existing Waybar config
WAYBAR_CFG=""
if [ -f "$WAYBAR_DIR/config.jsonc" ]; then
    WAYBAR_CFG="$WAYBAR_DIR/config.jsonc"
elif [ -f "$WAYBAR_DIR/config" ]; then
    WAYBAR_CFG="$WAYBAR_DIR/config"
else
    echo "Error: No Waybar config found in $WAYBAR_DIR" >&2
    exit 1
fi
WAYBAR_CSS="$WAYBAR_DIR/style.css"

echo ""
echo "==> Existing Waybar configuration detected:"
echo "  Config : $WAYBAR_CFG"
echo "  Style  : $WAYBAR_CSS"

if [ "$DRY_RUN" = "true" ]; then
    echo ""
    echo "[dry-run] Would back up $WAYBAR_CFG and $WAYBAR_CSS to $BACKUP_ROOT/"
    echo "[dry-run] Would install MusicBar files to $INSTALL_DIR/"
    echo "[dry-run] Would integrate group/musicbar into $WAYBAR_CFG and import musicbar.css into $WAYBAR_CSS"
    exit 0
fi

# 1. Back up existing Waybar files
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="$BACKUP_ROOT/musicbar-$TIMESTAMP"
mkdir -p "$BACKUP_DIR"
cp -a "$WAYBAR_CFG" "$BACKUP_DIR/"
[ -f "$WAYBAR_CSS" ] && cp -a "$WAYBAR_CSS" "$BACKUP_DIR/"
echo "==> Backup created at: $BACKUP_DIR"

# 2. Install MusicBar files into ~/.config/musicbar/
mkdir -p "$INSTALL_DIR/scripts" "$INSTALL_DIR/calendar"

# Preserve original pre-MusicBar backup path for uninstall.sh
if [ ! -f "$INSTALL_DIR/backup.path" ]; then
    printf '%s\n' "$BACKUP_DIR" > "$INSTALL_DIR/backup.path"
    printf '%s\n' "$(basename "$WAYBAR_CFG")" > "$INSTALL_DIR/backup.cfgname"
fi

# Preserve user-edited config.env on re-install
if [ ! -f "$INSTALL_DIR/config.env" ]; then
    cp -f "$REPO_DIR/config/config.env" "$INSTALL_DIR/config.env"
else
    echo "  [keep] Existing $INSTALL_DIR/config.env preserved"
fi

cp -f "$REPO_DIR/config/waybar-musicbar.jsonc" "$INSTALL_DIR/waybar-musicbar.jsonc"
cp -f "$REPO_DIR/styles/musicbar.css" "$INSTALL_DIR/musicbar.css"
cp -f "$REPO_DIR/scripts/"*.sh "$INSTALL_DIR/scripts/"
cp -f "$REPO_DIR/calendar/musicbar-calendar.py" "$INSTALL_DIR/calendar/musicbar-calendar.py"

chmod +x "$INSTALL_DIR/scripts/"*.sh "$INSTALL_DIR/calendar/musicbar-calendar.py"
echo "==> Installed MusicBar files to: $INSTALL_DIR"

# 3. Safely integrate MusicBar into Waybar config.jsonc
python3 - "$WAYBAR_CFG" <<'PYEOF'
import json
import re
import sys
from pathlib import Path

cfg_path = Path(sys.argv[1])
raw = cfg_path.read_text(encoding="utf-8")

# Strip // and /* */ comments outside strings for JSONC parsing
def strip_jsonc_comments(text: str) -> str:
    out = []
    i, n = 0, len(text)
    in_str = False
    esc = False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
        else:
            if c == '"':
                in_str = True
                out.append(c)
                i += 1
            elif c == "/" and i + 1 < n and text[i + 1] == "/":
                i += 2
                while i < n and text[i] != "\n":
                    i += 1
            elif c == "/" and i + 1 < n and text[i + 1] == "*":
                i += 2
                while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                    i += 1
                i += 2
            else:
                out.append(c)
                i += 1
    # Remove trailing commas before } or ]
    cleaned = re.sub(r",(\s*[}\]])", r"\1", "".join(out))
    return cleaned

data = json.loads(strip_jsonc_comments(raw))

# Add MusicBar include
include_entry = "~/.config/musicbar/waybar-musicbar.jsonc"
includes = data.get("include", [])
if isinstance(includes, str):
    includes = [includes]
if include_entry not in includes:
    includes.append(include_entry)

# Reconstruct dict keeping include near the top
new_data = {"include": includes}
for k, v in data.items():
    if k != "include":
        new_data[k] = v
data = new_data

# Preserve existing clock by moving it from modules-center to modules-right if needed
center = list(data.get("modules-center", []))
right = list(data.get("modules-right", []))

if "clock" in center:
    center = [m for m in center if m != "clock"]
    if "clock" not in right:
        right.append("clock")

if "group/musicbar" not in center:
    center.insert(0, "group/musicbar")

data["modules-center"] = center
data["modules-right"] = right

# Wire right-side clock click to open MusicBar's lightweight calendar popup
if "clock" in data and isinstance(data["clock"], dict):
    cal_cmd = "~/.config/musicbar/calendar/musicbar-calendar.py --toggle --align right"
    if "on-click" not in data["clock"]:
        data["clock"]["on-click"] = cal_cmd

cfg_path.write_text(json.dumps(data, indent=4, ensure_ascii=False) + "\n", encoding="utf-8")
PYEOF
echo "==> Updated Waybar config: $WAYBAR_CFG"

# 4. Import musicbar.css in Waybar style.css (idempotent)
IMPORT_LINE='@import "../musicbar/musicbar.css";'
if [ -f "$WAYBAR_CSS" ]; then
    if ! grep -Fq "$IMPORT_LINE" "$WAYBAR_CSS"; then
        printf '\n/* MusicBar */\n%s\n' "$IMPORT_LINE" >> "$WAYBAR_CSS"
        echo "==> Imported musicbar.css in: $WAYBAR_CSS"
    else
        echo "  [keep] musicbar.css already imported in $WAYBAR_CSS"
    fi
else
    printf '%s\n' "$IMPORT_LINE" > "$WAYBAR_CSS"
    echo "==> Created $WAYBAR_CSS with musicbar.css import"
fi

# 5. Optional safe Waybar reload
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
    echo "Installation complete!"
    echo "To apply changes without restarting Sway, reload Waybar:"
    echo "  pkill -x waybar; waybar &"
fi
