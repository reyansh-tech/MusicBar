#!/usr/bin/env python3
"""
musicbar-calendar.py — Lightweight, on-demand GTK3 calendar popup for MusicBar.
Runs only while visible (0 MB RAM when closed). Closes on focus-out or Escape.
Uses GtkLayerShell if available; otherwise floats cleanly under Sway.
"""

import argparse
import calendar
import datetime
import os
import signal
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, GLib, Gtk

HAS_LAYER_SHELL = False
try:
    gi.require_version("GtkLayerShell", "0.1")
    from gi.repository import GtkLayerShell

    HAS_LAYER_SHELL = True
except (ValueError, ImportError):
    pass

RUNTIME_DIR = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "musicbar")
PID_FILE = os.path.join(RUNTIME_DIR, "calendar.pid")

CALENDAR_CSS = b"""
window#musicbar-calendar {
    background-color: #19191C;
    color: #E8E4E1;
    border: 1px solid #2B272B;
    border-radius: 6px;
    font-family: "Adwaita Sans", "JetBrainsMono Nerd Font", sans-serif;
    font-size: 12px;
}

.cal-root {
    padding: 10px 12px 12px 12px;
}

.cal-header {
    margin-bottom: 8px;
}

.cal-nav-btn {
    background: transparent;
    border: none;
    border-radius: 4px;
    color: #AAA3A0;
    padding: 2px 8px;
    min-width: 24px;
    min-height: 24px;
    font-size: 14px;
    box-shadow: none;
}

.cal-nav-btn:hover {
    background-color: #302A2A;
    color: #E8E4E1;
}

.cal-title-btn {
    background: transparent;
    border: none;
    border-radius: 4px;
    color: #E8E4E1;
    font-weight: 600;
    font-size: 12.5px;
    padding: 2px 10px;
    box-shadow: none;
}

.cal-title-btn:hover {
    background-color: #302A2A;
    color: #D9825B;
}

.cal-weekday {
    color: #AAA3A0;
    font-size: 10.5px;
    font-weight: 600;
    padding: 2px 0 6px 0;
}

.cal-day {
    color: #E8E4E1;
    font-size: 11.5px;
    padding: 4px 2px;
    min-width: 26px;
    min-height: 22px;
    border-radius: 4px;
}

.cal-day-muted {
    color: #555054;
}

.cal-day-today {
    background-color: #D9825B;
    color: #19191C;
    font-weight: 700;
    border-radius: 4px;
}

.cal-day-weekend {
    color: #C98E9C;
}

.cal-footer {
    margin-top: 6px;
    padding-top: 6px;
    border-top: 1px solid #222126;
    color: #AAA3A0;
    font-size: 10.5px;
}
"""


def toggle_existing_instance() -> bool:
    """If an existing calendar popup is running, terminate it and return True."""
    if not os.path.exists(PID_FILE):
        return False
    try:
        with open(PID_FILE, "r", encoding="utf-8") as fh:
            pid = int(fh.read().strip())
        if pid > 0 and pid != os.getpid():
            os.kill(pid, signal.SIGTERM)
            try:
                os.unlink(PID_FILE)
            except OSError:
                pass
            return True
    except (ValueError, ProcessLookupError, PermissionError, OSError):
        try:
            os.unlink(PID_FILE)
        except OSError:
            pass
    return False


def write_pid() -> None:
    os.makedirs(RUNTIME_DIR, exist_ok=True)
    with open(PID_FILE, "w", encoding="utf-8") as fh:
        fh.write(str(os.getpid()))


def remove_pid() -> None:
    try:
        if os.path.exists(PID_FILE):
            with open(PID_FILE, "r", encoding="utf-8") as fh:
                if fh.read().strip() == str(os.getpid()):
                    os.unlink(PID_FILE)
    except OSError:
        pass


class MusicBarCalendar(Gtk.Window):
    def __init__(self, align: str = "center") -> None:
        super().__init__(type=Gtk.WindowType.TOPLEVEL)
        self.align = align
        self.today = datetime.date.today()
        self.view_year = self.today.year
        self.view_month = self.today.month
        self._ready_for_focus_out = False

        self.set_name("musicbar-calendar")
        self.set_title("MusicBar Calendar")
        self.set_role("musicbar-calendar")
        self.set_decorated(False)
        self.set_resizable(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_keep_above(True)
        self.set_type_hint(Gdk.WindowTypeHint.DIALOG)

        if HAS_LAYER_SHELL and GtkLayerShell.is_supported():
            GtkLayerShell.init_for_window(self)
            GtkLayerShell.set_layer(self, GtkLayerShell.Layer.OVERLAY)
            GtkLayerShell.set_namespace(self, "musicbar-calendar")
            GtkLayerShell.set_keyboard_mode(
                self, GtkLayerShell.KeyboardMode.ON_DEMAND
            )
            GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.TOP, True)
            GtkLayerShell.set_margin(self, GtkLayerShell.Edge.TOP, 6)
            if self.align == "right":
                GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.RIGHT, True)
                GtkLayerShell.set_margin(self, GtkLayerShell.Edge.RIGHT, 8)

        self._apply_css()
        self._build_ui()
        self._render_month()

        self.connect("destroy", self._on_quit)
        self.connect("key-press-event", self._on_key_press)
        self.connect("focus-out-event", self._on_focus_out)
        self.connect("realize", self._on_realize)

    def _apply_css(self) -> None:
        provider = Gtk.CssProvider()
        provider.load_from_data(CALENDAR_CSS)
        screen = Gdk.Screen.get_default()
        if screen is not None:
            Gtk.StyleContext.add_provider_for_screen(
                screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            )

    def _build_ui(self) -> None:
        root = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=0)
        root.get_style_context().add_class("cal-root")
        self.add(root)

        # Header: [<]  December 2026  [>]
        header = Gtk.Box(orientation=Gtk.Orientation.HORIZONTAL, spacing=4)
        header.get_style_context().add_class("cal-header")
        root.pack_start(header, False, False, 0)

        prev_btn = Gtk.Button(label="‹")
        prev_btn.set_relief(Gtk.ReliefStyle.NONE)
        prev_btn.set_can_focus(False)
        prev_btn.set_tooltip_text("Previous month")
        prev_btn.get_style_context().add_class("cal-nav-btn")
        prev_btn.connect("clicked", lambda *_: self._shift_month(-1))
        header.pack_start(prev_btn, False, False, 0)

        self.title_btn = Gtk.Button(label="")
        self.title_btn.set_relief(Gtk.ReliefStyle.NONE)
        self.title_btn.set_can_focus(False)
        self.title_btn.set_tooltip_text("Jump to today")
        self.title_btn.get_style_context().add_class("cal-title-btn")
        self.title_btn.connect("clicked", lambda *_: self._jump_today())
        header.pack_start(self.title_btn, True, True, 0)

        next_btn = Gtk.Button(label="›")
        next_btn.set_relief(Gtk.ReliefStyle.NONE)
        next_btn.set_can_focus(False)
        next_btn.set_tooltip_text("Next month")
        next_btn.get_style_context().add_class("cal-nav-btn")
        next_btn.connect("clicked", lambda *_: self._shift_month(1))
        header.pack_end(next_btn, False, False, 0)

        # Calendar grid (7 columns: Mo..Su)
        self.grid = Gtk.Grid()
        self.grid.set_column_homogeneous(True)
        self.grid.set_row_homogeneous(False)
        self.grid.set_column_spacing(2)
        self.grid.set_row_spacing(2)
        root.pack_start(self.grid, True, True, 0)

        weekdays = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
        for col, name in enumerate(weekdays):
            lbl = Gtk.Label(label=name)
            lbl.get_style_context().add_class("cal-weekday")
            self.grid.attach(lbl, col, 0, 1, 1)

        self.day_labels = []
        for row in range(1, 7):
            row_labels = []
            for col in range(7):
                lbl = Gtk.Label(label="")
                lbl.set_xalign(0.5)
                lbl.get_style_context().add_class("cal-day")
                self.grid.attach(lbl, col, row, 1, 1)
                row_labels.append(lbl)
            self.day_labels.append(row_labels)

        # Compact footer showing today's full date
        footer = Gtk.Label(label=self.today.strftime("%A, %d %B %Y"))
        footer.set_xalign(0.5)
        footer.get_style_context().add_class("cal-footer")
        root.pack_start(footer, False, False, 0)

    def _render_month(self) -> None:
        self.today = datetime.date.today()
        month_name = calendar.month_name[self.view_month]
        self.title_btn.set_label(f"{month_name} {self.view_year}")

        cal = calendar.Calendar(firstweekday=0)
        weeks = cal.monthdatescalendar(self.view_year, self.view_month)
        # Pad to 6 rows for stable window height when navigating months
        while len(weeks) < 6:
            last_day = weeks[-1][-1]
            weeks.append(
                [last_day + datetime.timedelta(days=i) for i in range(1, 8)]
            )

        for r, week in enumerate(weeks[:6]):
            for c, day_date in enumerate(week):
                lbl = self.day_labels[r][c]
                ctx = lbl.get_style_context()
                ctx.remove_class("cal-day-muted")
                ctx.remove_class("cal-day-today")
                ctx.remove_class("cal-day-weekend")

                lbl.set_text(str(day_date.day))
                if day_date == self.today:
                    ctx.add_class("cal-day-today")
                elif day_date.month != self.view_month:
                    ctx.add_class("cal-day-muted")
                elif c >= 5:
                    ctx.add_class("cal-day-weekend")

    def _shift_month(self, delta: int) -> None:
        m = self.view_month + delta
        y = self.view_year
        if m < 1:
            m = 12
            y -= 1
        elif m > 12:
            m = 1
            y += 1
        self.view_month = m
        self.view_year = y
        self._render_month()

    def _jump_today(self) -> None:
        self.today = datetime.date.today()
        self.view_year = self.today.year
        self.view_month = self.today.month
        self._render_month()

    def _on_realize(self, *_args) -> None:
        # Allow a brief settle period before arming focus-out auto-close
        GLib.timeout_add(180, self._arm_focus_out)
        if not HAS_LAYER_SHELL and os.environ.get("SWAYSOCK"):
            GLib.timeout_add(30, self._position_in_sway)

    def _arm_focus_out(self) -> bool:
        self._ready_for_focus_out = True
        return False

    def _position_in_sway(self) -> bool:
        """Position floating popup cleanly below the top Waybar when GtkLayerShell is absent."""
        try:
            out = subprocess.check_output(
                ["swaymsg", "-t", "get_outputs"],
                stderr=subprocess.DEVNULL,
                text=True,
                timeout=1,
            )
            import json

            outputs = json.loads(out)
            focused = next((o for o in outputs if o.get("focused")), outputs[0])
            rect = focused.get("rect", {})
            screen_w = int(rect.get("width", 1920))
            win_w = max(self.get_allocated_width(), 244)
            if self.align == "right":
                pos_x = max(8, screen_w - win_w - 8)
            else:
                pos_x = max(8, (screen_w - win_w) // 2)
            pos_y = 34
            subprocess.Popen(
                [
                    "swaymsg",
                    f'[title="^MusicBar Calendar$"] floating enable, border none, move position {pos_x} px {pos_y} px',
                ],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except Exception:
            pass
        return False

    def _on_key_press(self, _widget, event) -> bool:
        if event.keyval == Gdk.KEY_Escape:
            self._on_quit()
            return True
        if event.keyval in (Gdk.KEY_Left, Gdk.KEY_Page_Up):
            self._shift_month(-1)
            return True
        if event.keyval in (Gdk.KEY_Right, Gdk.KEY_Page_Down):
            self._shift_month(1)
            return True
        if event.keyval in (Gdk.KEY_Home, Gdk.KEY_t):
            self._jump_today()
            return True
        return False

    def _on_focus_out(self, *_args) -> bool:
        if self._ready_for_focus_out:
            self._on_quit()
        return False

    def _on_quit(self, *_args) -> None:
        remove_pid()
        Gtk.main_quit()


def main() -> None:
    parser = argparse.ArgumentParser(description="MusicBar lightweight calendar popup")
    parser.add_argument(
        "--toggle",
        action="store_true",
        help="Close existing calendar popup if already open",
    )
    parser.add_argument(
        "--align",
        choices=["center", "right"],
        default="center",
        help="Horizontal alignment below Waybar",
    )
    args = parser.parse_args()

    if args.toggle and toggle_existing_instance():
        return

    write_pid()
    signal.signal(signal.SIGTERM, lambda *_: (remove_pid(), Gtk.main_quit()))
    signal.signal(signal.SIGINT, lambda *_: (remove_pid(), Gtk.main_quit()))

    win = MusicBarCalendar(align=args.align)
    win.show_all()
    Gtk.main()


if __name__ == "__main__":
    main()
