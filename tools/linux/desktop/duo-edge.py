#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Duo edge helper for the Phosh session (2026-11-06), one process for both digitizers:

1. HINGE-EDGE CORRECTION. Next to the hinge the digitizer squeezes its last ~7 % of width into the last ~1 %: three
   taps aimed at Delfin's "+" (true x ~0.93 on DSI-1) all reported x = 0.990 (raw Y ~70 of 0..7200), so buttons by the
   hinge could not be hit. Each iptsd virtual touchscreen is grabbed and re-emitted through a uinput touchscreen
   ("Duo edge <ID>", same IDs/ranges; rule 81-duo-edge-touch.rules gives it WL_OUTPUT + the portrait calibration
   0 -1 1 -1 0 1, i.e. x = 1 - v, y = 1 - u) with the hinge band stretched back out (outer edges untouched).
2. OUTER-EDGE SWIPE = MOVE THE APP TO THE OTHER SCREEN (request: "swipe in from the ouside to move to the other
   screen"). A contact that starts in the outer edge band and travels >= 35 % of the width toward the hinge within
   1 s, mostly sideways, runs duo-move-window right (left screen DSI-1) or left (right screen DSI-2). Portrait only:
   rotated, the outer edges are Phosh's top/bottom swipe edges.
3. AUTO-ROTATE (request: "i only want orientation locked on the keyboard app, other auto should work"). Phosh rotates
   its primary screen (DSI-1) from iio-sensor-proxy; this helper polls wlr-randr, gives DSI-2 the same transform,
   places it where it physically is (DSI-1 stays at 0,0: changing the primary's geometry crashed Phosh 0.47 once) and
   rotates every touch from the physical portrait frame into the rotated output, so the fixed udev calibration stays.

Runs as the session user (group input: /dev/input + /dev/uinput). Started by /etc/xdg/autostart/org.duo.Edge.desktop
in Phosh only; the desktop session (keyboard app: orientation stays locked there) never starts it.
usage: duo-edge.py [--no-correct] [--no-swipe] [--no-rotate] [--log]
env DUO_ROT_FLIP=1 swaps the 90/270 sense (if a rotated screen lands on the wrong side / touch is mirrored)."""
import bisect, os, re, select, subprocess, sys, threading, time
import evdev
from evdev import ecodes as E, UInput

# hinge curves in physical portrait x (reported -> corrected), monotonic, pinned at 0 and 1
# DSI-1 (left screen): hinge at x = 1.  Reported 0.990 <- true ~0.93 (Delfin "+", 2026-11-06 taps; + works with this)
CURVE_LEFT = ([0.0, 0.90, 0.985, 0.995, 1.0], [0.0, 0.90, 0.925, 0.95, 1.0])
# DSI-2 (right screen): hinge at x = 0, the same band mirrored (both digitizers are mounted alike)
CURVE_RIGHT = ([1 - x for x in reversed(CURVE_LEFT[0])], [1 - y for y in reversed(CURVE_LEFT[1])])
SCREEN = {0x0C02: ("left", "DSI-1", CURVE_LEFT), 0x0C01: ("right", "DSI-2", CURVE_RIGHT)}
EDGE_START, SWIPE_DX, SWIPE_T = 0.04, 0.35, 1.0
LOG = "--log" in sys.argv
FLIP = os.environ.get("DUO_ROT_FLIP") == "1"
# phoc already applies the output transform to touch (verified 2026-11-06: rotating here too made every tap wrong),
# so touch is NOT rotated here; DUO_TOUCH_ROT=1 turns it back on for a compositor that doesn't
ROT_TOUCH = os.environ.get("DUO_TOUCH_ROT", "0") == "1"
HOLD_T, SWALLOW_DX = 0.25, 0.06   # outer-edge hold: decide within 250 ms; >= 6 % inward = the move swipe (swallowed)
TB_EDGE = 0.03         # right screen: contacts starting this close to the top/bottom go to the left screen
T = {"DSI-1": "normal", "DSI-2": "normal"}     # current transforms (wlr-randr)

def apply(c, v):
    xs, ys = c; i = max(1, min(len(xs) - 1, bisect.bisect_left(xs, v)))
    x0, x1, y0, y1 = xs[i - 1], xs[i], ys[i - 1], ys[i]
    return y0 if x1 == x0 else y0 + (y1 - y0) * (v - x0) / (x1 - x0)

def rot(t):
    if FLIP and t in ("90", "270"): return "270" if t == "90" else "90"
    return t

def to_output(t, px, py):
    """physical portrait (x right, y down; hinge vertical) -> normalized coords in the output rotated by t"""
    t = rot(t)
    if t == "90": return 1 - py, px          # physical right = output down
    if t == "180": return 1 - px, 1 - py
    if t == "270": return py, 1 - px         # physical right = output up
    return px, py

# ---------------------------------------------------------------- rotation follower (DSI-2 copies DSI-1)
def randr(*a):
    return subprocess.run(["wlr-randr", *a], capture_output=True, text=True, timeout=5).stdout

P_SCALE, L_SCALE = 3.0, 2.5   # portrait 450x600 logical; landscape at 3 was only 450 tall (Calculator cut off)

def follow():
    while True:
        try:
            cur, out = None, {}
            for line in randr().splitlines():
                m = re.match(r"^(\S+) ", line)
                if m: cur = m.group(1); out[cur] = {}
                m = re.search(r"Transform: (\S+)", line)
                if m and cur: out[cur]["t"] = m.group(1)
                m = re.search(r"Position: (-?\d+),(-?\d+)", line)
                if m and cur: out[cur]["pos"] = (int(m.group(1)), int(m.group(2)))
                m = re.search(r"Scale: ([\d.]+)", line)
                if m and cur: out[cur]["scale"] = float(m.group(1))
            for o in T:
                if o in out and "t" in out[o]: T[o] = out[o]["t"]
            if "DSI-1" in out and "DSI-2" in out and "--no-rotate" not in sys.argv:
                t = T["DSI-1"]; r = rot(t)
                land = r in ("90", "270")
                s = L_SCALE if land else P_SCALE
                if abs(out["DSI-1"].get("scale", s) - s) > 0.01 and "--no-scale" not in sys.argv:
                    print("rotation %s: DSI-1 -> scale %.1f" % (t, s), flush=True)
                    randr("--output", "DSI-1", "--scale", "%.1f" % s)
                    time.sleep(0.3); continue    # re-read: place DSI-2 only from the scale DSI-1 really has
                # DSI-2 follows DSI-1's ACTUAL scale (2026-11-07: placing it from the wanted scale 3.0 while DSI-1 was
                # still at 2.5 = 540 px wide put DSI-2 at x=450, overlapping DSI-1 -> a window showed on both screens)
                s = out["DSI-1"].get("scale", s)
                W = round(1350 / s)              # the hinge-side length of a panel in logical px
                # where DSI-2 physically is (to the right of DSI-1 in portrait), in the rotated layout
                pos = {"normal": (W, 0), "90": (0, W), "180": (-W, 0), "270": (0, -W)}[r if r in ("90", "180", "270") else "normal"]
                if T["DSI-2"] != t or out["DSI-2"].get("pos") != pos or abs(out["DSI-2"].get("scale", s) - s) > 0.01:
                    print("rotation %s: DSI-2 -> transform %s scale %.1f at %d,%d" % (t, t, s, *pos), flush=True)
                    randr("--output", "DSI-2", "--transform", t, "--scale", "%.1f" % s, "--pos", "%d,%d" % pos)
                    T["DSI-2"] = t
        except Exception as ex:
            if LOG: print("follow:", ex, flush=True)
        time.sleep(0.5)

# ---------------------------------------------------------------- one digitizer
class Screen:
    def __init__(self, dev, side, output, curve):
        self.dev, self.side, self.output, self.curve = dev, side, output, curve
        ab = dict(dev.capabilities()[E.EV_ABS])
        self.xr, self.yr = ab[E.ABS_MT_POSITION_X], ab[E.ABS_MT_POSITION_Y]
        self.ui = None
        if "--no-correct" not in sys.argv:
            caps = dev.capabilities(absinfo=True); caps.pop(E.EV_SYN, None)
            self.ui = UInput(caps, name="Duo edge %04X:%04X" % (dev.info.vendor, dev.info.product),
                             vendor=dev.info.vendor, product=dev.info.product, version=dev.info.version,
                             bustype=dev.info.bustype, input_props=dev.input_props())
            dev.grab()
        self.slot, self.c, self.raw, self.dirty, self.st = 0, {}, {}, set(), [None, None]
        self.slot_max = ab[E.ABS_MT_SLOT].max if E.ABS_MT_SLOT in ab else 9
        self.peer, self.pend, self.redir = None, {}, set()   # new contacts (slot -> tracking id), forwarded slots
        self.held, self.swallow = {}, set()                  # outer-edge contacts on hold (slot -> tid), swallowed

    def phys(self, rx, ry):            # raw -> physical portrait (x = 1 - v, y = 1 - u)
        return (1 - (ry - self.yr.min) / (self.yr.max - self.yr.min),
                1 - (rx - self.xr.min) / (self.xr.max - self.xr.min))

    def out_raw(self, rx, ry):         # raw -> corrected + rotated raw (the udev matrix then gives output coords)
        px, py = self.phys(rx, ry)
        return self.raw_from_phys(min(max(apply(self.curve, px), 0.0), 1.0), py)

    def raw_from_phys(self, px, py):
        lx, ly = to_output(T[self.output], px, py) if ROT_TOUCH else (px, py)
        u, v = 1 - ly, 1 - lx
        return (round(self.xr.min + u * (self.xr.max - self.xr.min)), round(self.yr.min + v * (self.yr.max - self.yr.min)))

    # ---- edge swipes forwarded from the other screen (Phosh's top bar / home bar exist on DSI-1 only)
    def inject(self, phase, px=0.0, py=0.0):
        R = self.slot_max
        if phase == "start":
            self.inj_id = (getattr(self, "inj_id", 60000) + 1) % 65000 or 60001
            self.w(E.EV_ABS, E.ABS_MT_SLOT, R); self.w(E.EV_ABS, E.ABS_MT_TRACKING_ID, self.inj_id)
            if not self.c: self.w(E.EV_KEY, E.BTN_TOUCH, 1)
        else:
            self.w(E.EV_ABS, E.ABS_MT_SLOT, R)
        if phase == "end":
            self.w(E.EV_ABS, E.ABS_MT_TRACKING_ID, -1)
            if not self.c: self.w(E.EV_KEY, E.BTN_TOUCH, 0)
        else:
            ox, oy = self.raw_from_phys(px, py)
            self.w(E.EV_ABS, E.ABS_MT_POSITION_X, ox); self.w(E.EV_ABS, E.ABS_MT_POSITION_Y, oy)
        self.w(E.EV_ABS, E.ABS_MT_SLOT, self.slot); self.w(E.EV_SYN, E.SYN_REPORT, 0)

    def track(self, rx, ry):
        s = self.c.get(self.slot)
        if s is None: return
        p = self.phys(rx, ry)
        if s["start"] is None: s["start"] = p
        s["now"] = p

    def lift(self, s):
        if not s.get("start") or "--no-swipe" in sys.argv: return
        (x0, y0), (x1, y1), dt = s["start"], s["now"], time.time() - s["t0"]
        dx, dy = x1 - x0, abs(y1 - y0) * 1800 / 1350      # same units (panel 1350 x 1800)
        if LOG: print("%s: %.3f,%.3f -> %.3f,%.3f in %.2f s" % (self.side, x0, y0, x1, y1, dt), flush=True)
        if dt > SWIPE_T or T[self.output] != "normal": return
        if self.side == "left" and x0 <= EDGE_START and dx >= SWIPE_DX and dy < dx:
            d = "right"
        elif self.side == "right" and x0 >= 1 - EDGE_START and -dx >= SWIPE_DX and dy < -dx:
            d = "left"
        else:
            return
        print("edge swipe on the %s screen -> move the app %s" % (self.side, d), flush=True)
        subprocess.Popen(["duo-move-window", d], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def w(self, t, c, v):
        if self.ui: self.ui.write(t, c, v)

    def handle(self, ev):
        if ev.type == E.EV_ABS:
            if ev.code == E.ABS_MT_SLOT:
                self.slot = ev.value
            elif ev.code == E.ABS_MT_TRACKING_ID:
                if ev.value < 0:
                    s = self.c.pop(self.slot, None)
                    last_raw = self.raw.pop(self.slot, None); self.dirty.discard(self.slot)
                    if self.pend.pop(self.slot, None) is not None: return     # never emitted
                    if self.slot in self.redir:
                        self.redir.discard(self.slot); self.peer.inject("end"); return
                    if self.slot in self.swallow:                            # a move-swipe: the app never saw it
                        self.swallow.discard(self.slot)
                        if s: self.lift(s)
                        return
                    if self.slot in self.held:                               # a short edge tap: replay it now
                        self.release(self.slot, last_raw); self.w(E.EV_SYN, E.SYN_REPORT, 0)
                        self.w(E.EV_ABS, E.ABS_MT_SLOT, self.slot)
                    if s: self.lift(s)
                else:
                    self.c[self.slot] = {"start": None, "t0": time.time()}
                    self.raw[self.slot] = [None, None]
                    self.pend[self.slot] = ev.value     # emitted at SYN, once we know where it starts
                    return
            elif ev.code in (E.ABS_MT_POSITION_X, E.ABS_MT_POSITION_Y):
                r = self.raw.setdefault(self.slot, [None, None])
                r[0 if ev.code == E.ABS_MT_POSITION_X else 1] = ev.value
                self.dirty.add(self.slot)
                return                                  # emitted (corrected + rotated) at SYN_REPORT
            elif ev.code in (E.ABS_X, E.ABS_Y):
                self.st[0 if ev.code == E.ABS_X else 1] = ev.value
                return
        hidden = self.redir | set(self.held) | self.swallow
        if ev.type == E.EV_KEY and ev.code == E.BTN_TOUCH and hidden and len(self.c) <= len(hidden & set(self.c)):
            self.btn_hidden = ev.value == 1
            return                                      # only forwarded / held / swallowed contacts down
        if ev.type == E.EV_SYN and ev.code == E.SYN_REPORT:
            moved = False
            for sl, tid in list(self.pend.items()):
                r = self.raw.get(sl)
                if not r or None in r: continue
                del self.pend[sl]
                px, py = self.phys(*r)
                if (self.side == "right" and self.peer and T["DSI-1"] == T["DSI-2"] == "normal"
                        and (py <= TB_EDGE or py >= 1 - TB_EDGE) and "--no-forward" not in sys.argv):
                    self.redir.add(sl); self.dirty.discard(sl); self.peer.inject("start", px, py)
                    if LOG: print("right screen %s-edge swipe -> forwarded to the left screen" % ("top" if py < 0.5 else "bottom"), flush=True)
                    if len(self.c) <= len(self.redir): self.w(E.EV_KEY, E.BTN_TOUCH, 0)
                elif self.outer_edge(px):
                    # HOLD a contact that starts on the outer edge: a fast inward move = the move-app swipe, which is
                    # swallowed (the app below never sees it); anything else is replayed after HOLD_T
                    self.held[sl] = tid; self.track_slot(sl, r); self.dirty.discard(sl)
                else:
                    self.w(E.EV_ABS, E.ABS_MT_SLOT, sl); self.w(E.EV_ABS, E.ABS_MT_TRACKING_ID, tid); moved = True
            for sl, tid in list(self.held.items()):
                r = self.raw.get(sl); s = self.c.get(sl)
                if not r or None in r or not s: continue
                self.track_slot(sl, r)
                x0, x1 = s["start"][0], s["now"][0]
                inward = (x1 - x0) if self.side == "left" else (x0 - x1)
                if inward >= SWALLOW_DX:
                    del self.held[sl]; self.swallow.add(sl)
                    if LOG: print("%s screen: edge swipe swallowed" % self.side, flush=True)
                elif time.time() - s["t0"] > HOLD_T:
                    self.release(sl, r); moved = True
            for sl in list(self.swallow & self.dirty):
                self.track_slot(sl, self.raw[sl])
            self.dirty -= self.swallow | set(self.held)
            for sl in sorted(self.redir & self.dirty):
                self.peer.inject("move", *self.phys(*self.raw[sl])); self.dirty.discard(sl)
            for sl in sorted(self.dirty):
                r = self.raw.get(sl)
                if not r or None in r or sl in self.pend: continue
                self.track_slot(sl, r)
                ox, oy = self.out_raw(*r)
                self.w(E.EV_ABS, E.ABS_MT_SLOT, sl); self.w(E.EV_ABS, E.ABS_MT_POSITION_X, ox)
                self.w(E.EV_ABS, E.ABS_MT_POSITION_Y, oy); moved = True
            if moved: self.w(E.EV_ABS, E.ABS_MT_SLOT, self.slot)
            self.dirty.clear()
            if None not in self.st:
                ox, oy = self.out_raw(*self.st)
                self.w(E.EV_ABS, E.ABS_X, ox); self.w(E.EV_ABS, E.ABS_Y, oy)
        self.w(ev.type, ev.code, ev.value)

    def outer_edge(self, px):
        if "--no-swipe" in sys.argv or "--no-hold" in sys.argv or T[self.output] != "normal": return False
        return px <= EDGE_START if self.side == "left" else px >= 1 - EDGE_START

    def release(self, sl, r):
        """replay a held edge contact to the app: its tracking id at the CURRENT position r (+ BTN_TOUCH if hidden)"""
        tid = self.held.pop(sl)
        if getattr(self, "btn_hidden", False): self.w(E.EV_KEY, E.BTN_TOUCH, 1); self.btn_hidden = False
        self.w(E.EV_ABS, E.ABS_MT_SLOT, sl); self.w(E.EV_ABS, E.ABS_MT_TRACKING_ID, tid)
        if r and None not in r:
            ox, oy = self.out_raw(*r)
            self.w(E.EV_ABS, E.ABS_MT_POSITION_X, ox); self.w(E.EV_ABS, E.ABS_MT_POSITION_Y, oy)

    def track_slot(self, sl, r):
        cur, self.slot = self.slot, sl
        self.track(*r)
        self.slot = cur

def main():
    screens = []
    for p in evdev.list_devices():
        d = evdev.InputDevice(p)
        if d.name.startswith("IPTSD Virtual Touchscreen") and d.info.product in SCREEN:
            side, output, curve = SCREEN[d.info.product]
            screens.append(Screen(d, side, output, curve)); print("%s screen: %s %s" % (side, d.path, d.name), flush=True)
    if not screens: sys.exit("no IPTSD virtual touchscreen found")
    side = {s.side: s for s in screens}
    if "left" in side and "right" in side and side["left"].ui: side["right"].peer = side["left"]
    threading.Thread(target=follow, daemon=True).start()
    by_fd = {s.dev.fd: s for s in screens}
    try:
        while True:
            r, _, _ = select.select(list(by_fd), [], [])
            for fd in r:
                s = by_fd[fd]
                for ev in s.dev.read(): s.handle(ev)
    finally:
        for s in screens:
            if s.ui:
                try: s.dev.ungrab()
                except OSError: pass
                s.ui.close()

main()
