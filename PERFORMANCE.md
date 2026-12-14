# MusicBar — Performance & Memory Report

All numbers below were **measured directly** on the live target system (Debian 13 Trixie, Sway, Waybar v0.12.0, Playerctl v2.4.1) using `/proc/<pid>/status` (`VmRSS`) and `/proc/<pid>/stat` CPU ticks via [`tests/benchmark.sh`](tests/benchmark.sh).

---

## 1. Memory Usage (Measured RSS)

| Component | Process(es) | Measured RSS | Notes |
|---|---|---|---|
| **Existing Waybar** | `waybar` | **56.32 MB** (57,676 KB) | Baseline Waybar with workspaces, audio, net, BT, battery, tray, clock |
| **MusicBar Watcher** | `bash musicbar-watch.sh` | **5.32 MB** (5,452 KB) | Event-driven loop, singleton-guarded |
| **MPRIS Listener** | `playerctl -a -s -F` | **7.86 MB** (8,044 KB) | Native C binary blocking on D-Bus signals |
| **MusicBar Helpers Subtotal** | 2 persistent processes | **13.18 MB** (13,496 KB) | Only overhead added by MusicBar |
| **Combined Total (Waybar + MusicBar)** | **3 processes** | **69.50 MB** (71,172 KB) | **PASS — 30.5 MB below the 100 MB limit** |
| **Calendar Popup (Closed)** | None | **0.00 MB** | Exits immediately on focus-out, `Esc`, or toggle |
| **Calendar Popup (Open)** | `python3 musicbar-calendar.py` | **63.77 MB** (65,304 KB) | Transient only while user views calendar; shares GTK3/Cairo/Pango pages with Waybar |

### Why RSS Stays Low
- **No Electron / WebView / Chromium / Node.js / persistent Python daemon.**
- **`exec` optimisation**: `waybar-musicbar.jsonc` launches `exec ~/.config/musicbar/scripts/musicbar-watch.sh`, eliminating the intermediate `sh -c` shell process (saving ~1.8 MB RSS and 1 process).
- **Signal-driven sibling modules**: `image#musicbar-art`, `prev`, `play`, and `next` use `signal: 8` (`SIGRTMIN+8`) and pure-bash state reads from `$XDG_RUNTIME_DIR/musicbar/` (tmpfs). They consume **0 MB** persistent RAM and only run for ~1–2 ms when playback state or artwork actually changes.
- **LRU Album Art Cache**: Each unique `mpris:artUrl` is resized once to a `36x36` PNG (~2–4 KB) in `~/.cache/musicbar/art/` (capped at 100 entries ≈ 300 KB disk). Subsequent hits take **~17–20 ms** with zero image decoding and zero network traffic.

---

## 2. CPU Usage (Measured over 10-Second Window)

| Component | Idle / Steady Playback CPU | Mechanism |
|---|---|---|
| `waybar` | **0.20%** | Native GTK3 event loop |
| `musicbar-watch.sh` + `playerctl -F` | **0.00% – 0.20%** | Blocks in kernel `read()` on D-Bus FIFO; 60s timeout only for midnight date rollover |

---

## 3. Reliability & Lifecycle Verification

Tested directly on the live Sway session:

| Scenario | Verified Behaviour |
|---|---|
| **Initial startup** | Renders within ~150 ms; bar height stays at exact `28px` (`1920x28` on `eDP-1`). |
| **Multiple MPRIS players** | Actively playing player (`chromium.instance2417`) automatically takes priority over paused player (`spotify`). |
| **Paused state** | Song title & artwork remain visible in muted text; pause icon switches to orange play icon (`󰐊`). |
| **No player / stopped / missing metadata** | Sibling controls and artwork hide cleanly (`class: "hidden"`); centre falls back to compact date or collapses in `auto` mode. |
| **Missing artwork** | Gracefully falls back to inline `󰎈` icon; zero broken image placeholders. |
| **Calendar popup** | Launches on demand, closes cleanly on toggle / `Esc` / focus-out, leaves **0** background processes. |
| **Waybar restart** | Singleton PID guard (`$XDG_RUNTIME_DIR/musicbar/watch.pid`) cleanly terminates any previous watcher + `playerctl` child; verified **0** orphan processes across consecutive reloads. |

---

## 4. Reproducing Measurements

```bash
./tests/test-musicbar.sh   # Functional verification
./tests/benchmark.sh       # Live RSS, CPU, and process count report
```
