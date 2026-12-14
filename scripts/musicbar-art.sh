#!/usr/bin/env bash
# musicbar-art.sh — Efficient album art resolver and local thumbnail cache
# Only uses mpris:artUrl exposed directly by the media player.
# Never queries external APIs or scrapes websites.

set -euo pipefail

CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/musicbar/config.env"
[ -f "$CONFIG_FILE" ] && source "$CONFIG_FILE"

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/musicbar/art"
ALLOW_REMOTE="${MUSICBAR_ALLOW_REMOTE_ART:-true}"
MAX_CACHE="${MUSICBAR_ART_CACHE_MAX:-100}"
THUMB_SIZE=36 # 2x HiDPI for 18px Waybar image module

mkdir -p "$CACHE_DIR"

art_url="${1:-}"
if [ -z "$art_url" ]; then
    exit 0
fi

# Deterministic cache key from the exact mpris:artUrl
hash_key="$(printf '%s' "$art_url" | sha256sum | cut -d' ' -f1)"
cached_png="$CACHE_DIR/${hash_key}.png"

# Fast path: cache hit — zero decoding, zero network
if [ -s "$cached_png" ]; then
    touch "$cached_png" 2>/dev/null || true
    printf '%s\n' "$cached_png"
    exit 0
fi

tmp_src="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/musicbar-art-src.XXXXXX")"
tmp_out="$(mktemp "${XDG_RUNTIME_DIR:-/tmp}/musicbar-art-out.XXXXXX.png")"
cleanup() {
    rm -f "$tmp_src" "$tmp_out"
}
trap cleanup EXIT

# Resolve source image from player-exposed URL
case "$art_url" in
    file://*)
        # Percent-decode file:// URI safely
        local_path="$(python3 -c 'import sys, urllib.parse; print(urllib.parse.unquote(urllib.parse.urlparse(sys.argv[1]).path))' "$art_url" 2>/dev/null || printf '%s' "${art_url#file://}")"
        if [ ! -r "$local_path" ]; then
            exit 0
        fi
        cp -f "$local_path" "$tmp_src" 2>/dev/null || exit 0
        ;;
    http://*|https://*)
        if [ "$ALLOW_REMOTE" != "true" ]; then
            exit 0
        fi
        if ! command -v curl >/dev/null 2>&1; then
            exit 0
        fi
        # Short timeout, strict size cap (2 MB), fail silently when offline
        if ! curl -fsSL --connect-timeout 2 --max-time 4 --max-filesize 2097152 -o "$tmp_src" "$art_url" 2>/dev/null; then
            exit 0
        fi
        ;;
    *)
        exit 0
        ;;
esac

if [ ! -s "$tmp_src" ]; then
    exit 0
fi

# Resize once to a crisp square thumbnail (aspect-ratio preserved via center crop)
resized=false
if command -v magick >/dev/null 2>&1; then
    if magick "$tmp_src" -auto-orient -thumbnail "${THUMB_SIZE}x${THUMB_SIZE}^" \
        -gravity center -extent "${THUMB_SIZE}x${THUMB_SIZE}" \
        -strip "png:$tmp_out" 2>/dev/null; then
        resized=true
    fi
elif command -v convert >/dev/null 2>&1; then
    if convert "$tmp_src" -auto-orient -thumbnail "${THUMB_SIZE}x${THUMB_SIZE}^" \
        -gravity center -extent "${THUMB_SIZE}x${THUMB_SIZE}" \
        -strip "png:$tmp_out" 2>/dev/null; then
        resized=true
    fi
else
    # Fallback: GdkPixbuf via Python GI (no ImageMagick required)
    if python3 - "$tmp_src" "$tmp_out" "$THUMB_SIZE" 2>/dev/null <<'PYEOF'
import sys
import gi
gi.require_version('GdkPixbuf', '2.0')
from gi.repository import GdkPixbuf

src, dst, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
pb = GdkPixbuf.Pixbuf.new_from_file(src)
w, h = pb.get_width(), pb.get_height()
if w <= 0 or h <= 0:
    sys.exit(1)
side = min(w, h)
x = (w - side) // 2
y = (h - side) // 2
cropped = pb.new_subpixbuf(x, y, side, side)
scaled = cropped.scale_simple(size, size, GdkPixbuf.InterpType.BILINEAR)
scaled.savev(dst, "png", [], [])
PYEOF
    then
        resized=true
    fi
fi

if [ "$resized" = "true" ] && [ -s "$tmp_out" ]; then
    mv -f "$tmp_out" "$cached_png"
    printf '%s\n' "$cached_png"

    # Lightweight LRU cache pruning (only runs on cache miss)
    count="$(find "$CACHE_DIR" -maxdepth 1 -name '*.png' -type f 2>/dev/null | wc -l)"
    if [ "$count" -gt "$MAX_CACHE" ]; then
        ls -1t "$CACHE_DIR"/*.png 2>/dev/null | tail -n +"$((MAX_CACHE + 1))" | xargs -r rm -f --
    fi
fi
