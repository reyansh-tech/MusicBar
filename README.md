# MusicBar — Lightweight macOS-Inspired Music-First Status Bar for Sway

**MusicBar** is a minimal, event-driven music status component integrated directly into **Waybar** on Debian 13 + Sway. It displays the currently playing track with a crisp 18px album art thumbnail and playback controls in the centre of your existing top bar, and intelligently falls back to a compact date (with an on-demand GTK3 calendar popup) when no media is active.

- **No competing bar** — integrates cleanly into your existing Waybar via native `include` and `@import`.
- **Event-driven, zero polling** — powered by a single `playerctl --all-players --follow` listener and `SIGRTMIN+8` Waybar signals.
- **Ultra-low memory** — **13.18 MB RSS** for MusicBar helpers (**69.50 MB** combined with Waybar; well under the 100 MB ceiling).
- **Zero idle background bloat** — calendar popup runs strictly on demand (**0.00 MB** when closed).

---

## Layout & Visual Design

MusicBar preserves your existing Waybar height (`28px`) and three-section layout:

| Section | Modules |
|---|---|
| **Left** | `sway/workspaces`, `sway/mode`, `sway/window` (preserved unchanged) |
| **Centre** | `group/musicbar`: `[18px Art] Song Title — Artist  󰒮 󰏤 󰒭` (or compact date fallback) |
| **Right** | `pulseaudio`, `network`, `bluetooth`, `battery`, `custom/notification`, `tray`, `clock` |

Palette (dark charcoal with restrained sunset-orange and dusty-pink accents):
- Background: `#19191C` / Secondary: `#222126` / Hover: `#302A2A`
- Primary text: `#E8E4E1` / Muted text: `#AAA3A0`
- Accent orange: `#D9825B` / Muted pink: `#C98E9C`

---

## Playback States & Date/Clock Integration

| State | Centre Display | Controls |
|---|---|---|
| **Playing** | `[Art] Title — Artist` | `󰒮` `󰏤` `󰒭` |
| **Paused** | `[Art] Title — Artist` (muted) | `󰒮` `󰐊` (orange) `󰒭` |
| **No player / Stopped / No metadata** | Compact date (`Mon, 14 Dec`) or hidden (see below) | Hidden |
| **Artwork unavailable** | `󰎈 Title — Artist` (inline icon, no broken image) | `󰒮` `󰏤`/`󰐊` `󰒭` |

### Avoiding Duplicate Dates (`MUSICBAR_FALLBACK_MODE`)

Configured in `~/.config/musicbar/config.env`:

- `auto` *(default)*: Inspects your Waybar `clock` format. Because your existing clock (`{:%a %d %b  %H:%M}`) already displays the date on the right, MusicBar hides the central date when idle to avoid duplicate dates, while clicking the right-side clock opens the MusicBar calendar popup. If you change your right-side clock to time-only (`{:%H:%M}`), `auto` automatically shows `Mon, 14 Dec` in the centre when idle.
- `date`: Always shows the compact date in the centre when no music is active.
- `hidden`: Always collapses the centre module when no music is active.

---

## Project Structure

```
MusicBar/
├── README.md
├── PERFORMANCE.md
├── TROUBLESHOOTING.md
├── install.sh                 # Dependency check, backup, non-destructive integration
├── uninstall.sh               # Clean removal and restoration of previous Waybar config
├── config/
│   ├── config.env             # User-editable MusicBar settings
│   └── waybar-musicbar.jsonc  # Native Waybar group & module definitions
├── scripts/
│   ├── musicbar-watch.sh      # Single event-driven MPRIS watcher (playerctl -F)
│   ├── musicbar-module.sh     # One-shot renderer for art & prev/play/next buttons
│   ├── musicbar-art.sh        # Local 36x36 (2x HiDPI) thumbnail cache (LRU)
│   ├── musicbar-control.sh    # Sends MPRIS commands to the exact active player
│   └── musicbar-click.sh      # Context-aware click handler (play/pause or calendar)
├── styles/
│   └── musicbar.css           # Minimal macOS-inspired dark styling
├── calendar/
│   └── musicbar-calendar.py   # Lightweight on-demand GTK3 calendar popup
└── tests/
    ├── test-musicbar.sh       # Automated functional test suite
    └── benchmark.sh           # Real RSS memory & CPU measurement script
```

---

## Installation

### Preview changes first (dry run)
```bash
./install.sh --dry-run
```

### Install and reload Waybar
```bash
./install.sh --reload
```

What `install.sh` does:
1. Verifies required Debian packages (`waybar`, `playerctl`, `python3`, `python3-gi`, `gir1.2-gtk-3.0`) and optional packages (`curl`, `imagemagick`, `gir1.2-gtklayershell-0.1`).
2. Backs up your existing `~/.config/waybar/config.jsonc` and `~/.config/waybar/style.css` to `~/.config/waybar/backups/musicbar-<timestamp>/`.
3. Installs MusicBar files into `~/.config/musicbar/` (preserving any existing `config.env`).
4. Adds `"include": ["~/.config/musicbar/waybar-musicbar.jsonc"]` and `@import "../musicbar/musicbar.css";` without overwriting your other modules.
5. Never modifies KDE Plasma, never logs you out, and never restarts Sway.

---

## Uninstallation & Recovery

To remove MusicBar completely and restore your exact pre-MusicBar Waybar configuration:

```bash
./uninstall.sh --reload
```

This removes `~/.config/musicbar/`, `~/.cache/musicbar/`, and `$XDG_RUNTIME_DIR/musicbar/`, and restores your original Waybar files from the recorded backup.

---

## Interactions

- **Click artwork or song title**: Play/pause the active player.
- **Scroll on song title**: Next track (scroll up) / Previous track (scroll down).
- **Click `󰒮` / `󰏤`/`󰐊` / `󰒭`**: Previous / Play-Pause / Next on the exact active MPRIS player.
- **Click right-side clock (or centre date fallback)**: Toggle the compact GTK3 calendar popup (`‹`/`›` or arrow keys to change month, click month header or `t` to jump to today, `Esc` or click outside to close).

---

## License

MIT License — see [LICENSE](LICENSE) for details.
