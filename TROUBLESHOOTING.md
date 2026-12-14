# MusicBar — Troubleshooting Guide

## 1. MusicBar Does Not Appear in Waybar

1. Check that Waybar loaded the included module file:
   ```bash
   pkill -x waybar; waybar
   ```
   Look for: `Including resource file: ~/.config/musicbar/waybar-musicbar.jsonc`.
2. Verify `~/.config/musicbar/scripts/musicbar-watch.sh` is executable:
   ```bash
   ls -l ~/.config/musicbar/scripts/
   ```
3. Check the live runtime state:
   ```bash
   cat "$XDG_RUNTIME_DIR/musicbar/state"
   cat "$XDG_RUNTIME_DIR/musicbar/player"
   ```

---

## 2. Music Is Playing, But MusicBar Shows Nothing / Date Fallback

1. Confirm the media player exposes MPRIS on D-Bus:
   ```bash
   playerctl -a metadata --format '{{playerInstance}} | {{status}} | {{title}} | {{artist}}'
   ```
2. If `playerctl` returns `No players found`:
   - For **Firefox**: ensure `media.hardwaremediakeys.enabled` is `true` in `about:config`.
   - For **Chromium / Brave**: ensure Hardware Media Key Handling is enabled in `chrome://flags`.
   - For **mpv**: install `mpv-mpris` (`sudo apt install mpv-mpris`).
3. If your player is listed in `MUSICBAR_IGNORE_PLAYERS` in `~/.config/musicbar/config.env`, remove it and reload Waybar.

---

## 3. Centre Date Does Not Show When No Music Is Playing

By default, `MUSICBAR_FALLBACK_MODE="auto"` hides the central date if your existing Waybar `clock` module already shows a date (to prevent duplicate dates).

- To **always** show the compact date in the centre when idle, edit `~/.config/musicbar/config.env`:
  ```bash
  MUSICBAR_FALLBACK_MODE="date"
  ```
  Then reload Waybar (`pkill -x waybar; swaymsg exec waybar`).
- Alternatively, change your right-side `clock` format in `~/.config/waybar/config.jsonc` to `"{:%H:%M}"` — `auto` mode will then automatically show `Mon, 14 Dec` in the centre when idle.

---

## 4. Album Art Does Not Show

- If a player does not expose `mpris:artUrl`, MusicBar intentionally displays the inline `󰎈` icon instead of scraping external websites.
- For remote artwork URLs exposed by players like Spotify (`https://i.scdn.co/...`), ensure `curl` is installed and `MUSICBAR_ALLOW_REMOTE_ART="true"` in `~/.config/musicbar/config.env`.
- Clear the thumbnail cache if an image was corrupted:
  ```bash
  rm -rf ~/.cache/musicbar/art/*
  ```

---

## 5. Calendar Popup Positioning or Behaviour

- **Optional native Wayland layer-shell positioning**: MusicBar's calendar automatically uses `GtkLayerShell` if installed, and falls back to a borderless floating Sway window otherwise. For pixel-perfect Wayland layer-shell anchoring (zero Sway IPC positioning needed):
  ```bash
  sudo apt install gir1.2-gtklayershell-0.1
  ```
- Test launching the calendar directly to see any Python/GTK errors:
  ```bash
  ~/.config/musicbar/calendar/musicbar-calendar.py --align right
  ```

---

## 6. Playback Icons Look Like Missing Boxes (`□`)

MusicBar uses Nerd Font media glyphs (`󰒮`, `󰏤`, `󰐊`, `󰒭`, `󰎈`). Your system already has `JetBrainsMono Nerd Font` installed; if you change Waybar's `font-family` in `~/.config/waybar/style.css`, keep `"JetBrainsMono Nerd Font"` in the fallback list.

---

## 7. Reverting Everything Safely

Run `./uninstall.sh --reload` from the `MusicBar/` directory. Your original pre-MusicBar `~/.config/waybar/config.jsonc` and `~/.config/waybar/style.css` are automatically restored from `~/.config/waybar/backups/`.
