#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Duo tap box (2026-11-06): touch-calibration check on one screen, end to end through phoc/Phosh.
Fullscreen on the given output (e.g. DSI-2); a red target walks through 4 corners + the centre. Tap it: a green dot
marks where the compositor delivered the touch, the error is logged, the target moves on. Log lines (stdout and
/tmp/duo-tapbox-<output>.log): "target <i> at x,y  tap at x,y  error dx,dy (px)". A correct calibration gives errors of
a few px; a flipped/rotated matrix shows up as the tap landing in the opposite/neighbouring corner.
usage (as the session user): WAYLAND_DISPLAY=wayland-0 python3 duo-tapbox.py DSI-2
needs py3-gobject3 + py3-cairo (without py3-cairo nothing is drawn: "foreign struct converter for 'cairo.Context'")."""
import math, sys, gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk, Gdk, GLib

OUT = sys.argv[1] if len(sys.argv) > 1 else "DSI-2"
# 3x3 grid (2026-11-06: enough points for a least-squares affine fit of the calibration, tools/linux/desktop/
# duo-touch-fit.py); row by row, top-left first
SPOTS = [(fx, fy) for fy in (0.1, 0.5, 0.9) for fx in (0.12, 0.5, 0.88)]
NAMES = [r + "-" + c for r in ("top", "mid", "bottom") for c in ("left", "centre", "right")]
# then EDGE SWIPES (2026-11-06, request: "i want your calibration app to include swipe from edge data"): one swipe in
# from each edge; the app logs where its drag began (window pixels) - the exact start relative to the PHYSICAL edge
# comes from the libinput recording that duo-touch-calib.sh runs underneath (the app window may not reach the screen
# edge on the primary screen, where Phosh's bars are)
EDGES = ["bottom", "top", "left", "right"]
LOG = open("/tmp/duo-tapbox-%s.log" % OUT, "w")
# --remote <fifo>: display only, driven by duo-touch-calib.py, which grabs the touchscreen itself (2026-11-06: Phosh's
# edge gestures fired instead of the app's swipe steps). Commands, one per line: "target fx fy n total",
# "edge-in NAME n total", "edge-out NAME n total", "mark fx fy", "msg TEXT", "done".
REMOTE = sys.argv[3] if len(sys.argv) > 3 and sys.argv[2] == "--remote" else None
ARROW = {"bottom": (0.5, 0.98, 0.5, 0.6), "top": (0.5, 0.02, 0.5, 0.4), "left": (0.02, 0.5, 0.4, 0.5), "right": (0.98, 0.5, 0.6, 0.5)}

class Remote(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Duo touch calibration " + OUT)
        self.state, self.marks = ["msg", "starting..."], []
        self.area = Gtk.DrawingArea(hexpand=True, vexpand=True); self.area.set_draw_func(self.draw)
        self.set_child(self.area)
        import threading
        threading.Thread(target=self.reader, daemon=True).start()

    def reader(self):
        for line in open(REMOTE):
            GLib.idle_add(self.command, line.split())

    def command(self, c):
        if not c: return False
        if c[0] == "mark": self.marks.append((float(c[1]), float(c[2])))
        else:
            self.state = c
            if c[0] == "done": GLib.timeout_add_seconds(4, self.close)
        self.area.queue_draw(); return False

    def draw(self, area, cr, w, h):
        cr.set_source_rgb(0.08, 0.08, 0.1); cr.paint()
        for fx, fy in self.marks:
            cr.set_source_rgb(0.2, 0.9, 0.3); cr.arc(fx * w, fy * h, 10, 0, 6.3); cr.fill()
        c = self.state; msg = " ".join(c[1:]) if c[0] == "msg" else ""
        if c[0] == "target":
            fx, fy = float(c[1]), float(c[2])
            cr.set_source_rgb(0.95, 0.2, 0.2); cr.arc(fx * w, fy * h, 26, 0, 6.3); cr.fill()
            cr.set_source_rgb(1, 1, 1); cr.arc(fx * w, fy * h, 6, 0, 6.3); cr.fill()
            msg = "tap the white dot (%s of %s)" % (c[3], c[4])
        elif c[0] in ("edge-in", "edge-out"):
            x0, y0, x1, y1 = ARROW[c[1]]
            if c[0] == "edge-out": x0, y0, x1, y1 = x1 * 0 + 0.5, 0.5, x0, y0
            # START = hollow ring + label; the END = an arrowhead (2026-11-06: a dot at the tip read as "start here")
            X0, Y0, X1, Y1 = x0 * w, y0 * h, x1 * w, y1 * h
            cr.set_source_rgb(0.3, 0.7, 1.0); cr.set_line_width(8)
            cr.move_to(X0, Y0); cr.line_to(X1, Y1); cr.stroke()
            ang = math.atan2(Y1 - Y0, X1 - X0)
            cr.move_to(X1 + 22 * math.cos(ang), Y1 + 22 * math.sin(ang))
            cr.line_to(X1 + 22 * math.cos(ang + 2.4), Y1 + 22 * math.sin(ang + 2.4))
            cr.line_to(X1 + 22 * math.cos(ang - 2.4), Y1 + 22 * math.sin(ang - 2.4)); cr.close_path(); cr.fill()
            cr.set_source_rgb(1, 0.85, 0.2); cr.set_line_width(5); cr.arc(X0, Y0, 20, 0, 6.3); cr.stroke()
            cr.set_font_size(16); cr.move_to(min(max(X0 - 24, 4), w - 60), min(max(Y0 + (-30 if Y0 > h / 2 else 42), 20), h - 8))
            cr.show_text("START")
            msg = ("swipe IN from the %s edge (start ON the edge)" if c[0] == "edge-in" else
                   "swipe OUT from the middle to the %s edge, off the glass") % c[1].upper() + " (%s of %s)" % (c[2], c[3])
        elif c[0] == "done":
            msg = "calibration done - thank you"
        cr.set_source_rgb(1, 1, 1); cr.select_font_face("Sans"); cr.set_font_size(17)
        cr.move_to(16, h * 0.3); cr.show_text("%s: %s" % (OUT, msg))

class Box(Gtk.ApplicationWindow):
    def __init__(self, app):
        super().__init__(application=app, title="Duo tap box " + OUT)
        self.i, self.taps, self.e = 0, [], 0
        self.area = Gtk.DrawingArea(hexpand=True, vexpand=True)
        self.area.set_draw_func(self.draw)
        g = Gtk.GestureClick(); g.connect("pressed", self.pressed); self.area.add_controller(g)
        d = Gtk.GestureDrag(); d.connect("drag-end", self.dragged); self.area.add_controller(d)
        self.set_child(self.area)

    def dragged(self, g, dx, dy):
        if self.i < len(SPOTS) or self.e >= len(EDGES) or abs(dx) + abs(dy) < 40:
            return
        ok, sx, sy = g.get_start_point()
        line = "edge %d %s swipe from %.0f,%.0f  moved %+.0f,%+.0f  t=%.3f  (area %dx%d)" % (
            self.e + 1, EDGES[self.e], sx, sy, dx, dy, GLib.get_monotonic_time() / 1e6,
            self.area.get_width(), self.area.get_height())
        print(line, flush=True); LOG.write(line + "\n"); LOG.flush()
        self.e += 1; self.area.queue_draw()
        if self.e >= len(EDGES):
            GLib.timeout_add_seconds(4, self.close)

    def target(self, w, h):
        fx, fy = SPOTS[self.i]
        return fx * w, fy * h

    def draw(self, area, cr, w, h):
        cr.set_source_rgb(0.08, 0.08, 0.1); cr.paint()
        for (x, y) in self.taps:
            cr.set_source_rgb(0.2, 0.9, 0.3); cr.arc(x, y, 10, 0, 6.3); cr.fill()
        cr.set_source_rgb(1, 1, 1); cr.select_font_face("Sans"); cr.set_font_size(18)
        if self.i < len(SPOTS):
            tx, ty = self.target(w, h)
            cr.set_source_rgb(0.95, 0.2, 0.2); cr.arc(tx, ty, 26, 0, 6.3); cr.fill()
            cr.set_source_rgb(1, 1, 1); cr.arc(tx, ty, 6, 0, 6.3); cr.fill()
            msg = "%s: tap the red circle (%d of %d)" % (OUT, self.i + 1, len(SPOTS))
        elif self.e < len(EDGES):
            edge = EDGES[self.e]
            msg = "%s: swipe IN from the %s edge (%d of %d)" % (OUT, edge.upper(), self.e + 1, len(EDGES))
            # an arrow from that edge toward the middle
            x0, y0, x1, y1 = {"bottom": (w / 2, h - 10, w / 2, h * 0.6), "top": (w / 2, 10, w / 2, h * 0.4),
                              "left": (10, h / 2, w * 0.4, h / 2), "right": (w - 10, h / 2, w * 0.6, h / 2)}[edge]
            cr.set_source_rgb(0.3, 0.7, 1.0); cr.set_line_width(8); cr.move_to(x0, y0); cr.line_to(x1, y1); cr.stroke()
            cr.arc(x1, y1, 14, 0, 6.3); cr.fill()
        else:
            msg = "%s: done - thank you" % OUT
        cr.set_source_rgb(1, 1, 1); cr.move_to(20, h * 0.3); cr.show_text(msg)

    def pressed(self, g, n, x, y):
        if self.i >= len(SPOTS):
            return
        w, h = self.area.get_width(), self.area.get_height()
        tx, ty = self.target(w, h)
        line = "target %d %s at %.0f,%.0f  tap at %.0f,%.0f  error %+.0f,%+.0f px  (area %dx%d)" % (
            self.i + 1, NAMES[self.i], tx, ty, x, y, x - tx, y - ty, w, h)
        print(line, flush=True); LOG.write(line + "\n"); LOG.flush()
        self.taps.append((x, y)); self.i += 1; self.area.queue_draw()

def activate(app):
    win = Remote(app) if REMOTE else Box(app)
    mons = Gdk.Display.get_default().get_monitors()
    mon = next((mons.get_item(k) for k in range(mons.get_n_items()) if mons.get_item(k).get_connector() == OUT), None)
    if mon is None:
        print("no monitor %s (have: %s)" % (OUT, [mons.get_item(k).get_connector() for k in range(mons.get_n_items())]))
    win.present()
    win.fullscreen_on_monitor(mon) if mon else win.fullscreen()

app = Gtk.Application(application_id="org.duo.TapBox" + OUT.replace("-", ""))
app.connect("activate", activate)
app.run([])
