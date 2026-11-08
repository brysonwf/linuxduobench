#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Touch calibration for one Duo screen (2026-11-06; run ON the phone as root inside the booted Phosh session).
Grabs the screen's touchscreen EXCLUSIVELY (Phosh's edge gestures cannot fire - request: "i just activated the swipe so i
couldn't use the app") and drives duo-tapbox.py --remote (display only) through a control FIFO:
  1. 9 taps on targets            -> error per target (mm) under the CURRENT calibration matrix
  2. 4 swipes IN from each edge    -> how close to the physical edge a touch can START
  3. 4 swipes OUT to each edge     -> how far toward the edge a touch is still tracked (request: "calibrate a swipe out")
  4. a least-squares raw -> screen affine fit of the taps, as a SUGGESTED libinput matrix (not applied), with the edge
     reach it would give (a fit must keep every edge reachable: 2026-11-06 a fit pulled one to 98.7 % = no swipe-up).
Raw digitizer values are read with python-evdev (py3-evdev); the grab is always released at the end.
usage: duo-touch-calib.py [DSI-1|DSI-2] [seconds per step=60]"""
import evdev, json, math, os, re, subprocess, sys, time
from evdev import ecodes as E

OUT = sys.argv[1] if len(sys.argv) > 1 else "DSI-2"; STEP = float(sys.argv[2]) if len(sys.argv) > 2 else 60
W_MM, H_MM = 85.0, 114.0                                  # portrait screen size (phoc output)
RULES = "/run/udev/rules.d/90-duo-touch.rules"
rule = next(l for l in open(RULES) if 'WL_OUTPUT}="%s"' % OUT in l)
node = re.search(r'KERNEL=="(event\d+)"', rule).group(1)
M = [float(v) for v in re.search(r'MATRIX}="([^"]+)"', rule).group(1).split()]
dev = evdev.InputDevice("/dev/input/" + node); ab = dict(dev.capabilities()[E.EV_ABS])
XR, YR = ab[E.ABS_MT_POSITION_X], ab[E.ABS_MT_POSITION_Y]
norm = lambda x, y: ((x - XR.min) / (XR.max - XR.min), (y - YR.min) / (YR.max - YR.min))
scr = lambda u, v, m=M: (m[0] * u + m[1] * v + m[2], m[3] * u + m[4] * v + m[5])

# the display side: tapbox in remote mode, as the session user
ph = subprocess.run("ps | grep '[l]ibexec/phosh' | awk '{print $1}' | head -1", shell=True, capture_output=True, text=True).stdout.strip()
user = subprocess.run(["stat", "-c", "%U", "/proc/" + ph], capture_output=True, text=True).stdout.strip()
env = " ".join(l for l in open("/proc/%s/environ" % ph).read().split("\0") if l.split("=")[0] in ("DBUS_SESSION_BUS_ADDRESS", "WAYLAND_DISPLAY", "XDG_RUNTIME_DIR"))
ctl = "/tmp/duo-tapbox-%s.ctl" % OUT
if os.path.exists(ctl): os.remove(ctl)
os.mkfifo(ctl); os.chmod(ctl, 0o666)
app = subprocess.Popen(["su", user, "-c", "cd /tmp; env %s python3 /usr/local/bin/duo-tapbox.py %s --remote %s" % (env, OUT, ctl)])
fifo = open(ctl, "w", buffering=1)
def say(*a): fifo.write(" ".join(str(x) for x in a) + "\n")
time.sleep(3)

def gesture(timeout):
    """one touch from down to up: list of normalized raw points, or None on timeout"""
    pts, slot, cur, down, t0 = [], 0, {}, False, time.time()
    while time.time() - t0 < timeout:
        ev = dev.read_one()
        if ev is None:
            time.sleep(0.005); continue
        if ev.type == E.EV_ABS:
            if ev.code == E.ABS_MT_SLOT: slot = ev.value
            elif ev.code == E.ABS_MT_TRACKING_ID:
                if ev.value >= 0 and not down: down, cur = True, {}
                elif ev.value < 0 and down and slot == 0:
                    return pts
            elif ev.code == E.ABS_MT_POSITION_X and slot == 0: cur["x"] = ev.value
            elif ev.code == E.ABS_MT_POSITION_Y and slot == 0: cur["y"] = ev.value
        elif ev.type == E.EV_SYN and down and "x" in cur and "y" in cur:
            pts.append(norm(cur["x"], cur["y"]))
    return None

R = {"output": OUT, "device": node, "matrix": M, "taps": [], "in": {}, "out": {}}
TARGETS = [(fx, fy) for fy in (0.1, 0.5, 0.9) for fx in (0.12, 0.5, 0.88)]
EDGES = ["bottom", "top", "left", "right"]
edist = lambda e, x, y: {"bottom": (1 - y) * H_MM, "top": y * H_MM, "left": x * W_MM, "right": (1 - x) * W_MM}[e]
if "--edges-only" in sys.argv: TARGETS = []
# --targets "fx,fy fx,fy ...": test exact spots, e.g. a header back button just under Phosh's top bar (2026-11-06)
if "--targets" in sys.argv:
    TARGETS = [tuple(float(v) for v in p.split(",")) for p in sys.argv[sys.argv.index("--targets") + 1].split()]
    EDGES = []
try:
    dev.grab()
    # a discarded first touch (2026-11-06: a run took 6 stray touches as answers before the user had seen the target)
    say("msg", "tap anywhere to START")
    if gesture(STEP) is None: say("msg", "no touch - stopped"); raise SystemExit(1)
    time.sleep(0.4)
    for i, (fx, fy) in enumerate(TARGETS):
        say("target", fx, fy, i + 1, len(TARGETS))
        g = gesture(STEP)
        if not g: say("msg", "skipped"); continue
        u, v = g[0]; sx, sy = scr(u, v)
        say("mark", sx, sy)
        R["taps"].append({"target": [fx, fy], "raw": [u, v], "screen": [sx, sy],
                          "err_mm": [(sx - fx) * W_MM, (sy - fy) * H_MM]})
    for kind in ("in", "out"):
        for n, e in enumerate(EDGES):
            say("edge-" + kind, e, n + 1, len(EDGES))
            g = gesture(STEP)
            if not g or len(g) < 3: continue
            # DIRECTION-PROOF (2026-11-06: most swipes went the other way - the arrow read as "start at the dot"): take
            # whichever end of the swipe is nearer that edge; "backwards" = the edge end was the end, not the start
            a, b = scr(*g[0]), scr(*g[-1]); da, db = edist(e, *a), edist(e, *b)
            p, d = (a, da) if da <= db else (b, db)
            R[kind][e] = {"start": list(a), "end": list(b), "screen": list(p), "dist_mm": d,
                          "backwards": (kind == "in") != (da <= db)}
    say("done")
finally:
    try: dev.ungrab()
    except OSError: pass

# report
print("== %s (%s), current matrix %s" % (OUT, node, " ".join("%g" % m for m in M)))
errs = [math.hypot(*t["err_mm"]) for t in R["taps"]]
if errs:
    print("taps: %d, error mean %.1f mm, max %.1f mm" % (len(errs), sum(errs) / len(errs), max(errs)))
for kind, what in (("in", "swipe from the edge"), ("out", "swipe to the edge")):
    for e in EDGES:
        if e in R[kind]:
            r = R[kind][e]
            print("  %-6s %-20s nearest point %4.1f mm from the edge (screen %.3f, %.3f)%s" % (
                e, what, r["dist_mm"], *r["screen"], "  [done backwards - still counts]" if r["backwards"] else ""))
best = {e: min(R[k][e]["dist_mm"] for k in ("in", "out") if e in R[k]) for e in EDGES if e in R["in"] or e in R["out"]}
if best:
    print("== edge reach (closest a touch got to each physical edge): " + ", ".join("%s %.1f mm" % kv for kv in best.items()))
if len(R["taps"]) >= 4:                                     # least-squares affine raw -> target
    def solve3(A, b):
        A = [r[:] + [b[i]] for i, r in enumerate(A)]
        for c in range(3):
            p = max(range(c, 3), key=lambda r: abs(A[r][c])); A[c], A[p] = A[p], A[c]
            for r in range(3):
                if r != c:
                    f = A[r][c] / A[c][c]; A[r] = [x - f * y for x, y in zip(A[r], A[c])]
        return [A[i][3] / A[i][i] for i in range(3)]
    S = [[0.0] * 3 for _ in range(3)]; bx = [0.0] * 3; by = [0.0] * 3
    for t in R["taps"]:
        x = (t["raw"][0], t["raw"][1], 1.0)
        for i in range(3):
            for j in range(3): S[i][j] += x[i] * x[j]
            bx[i] += x[i] * t["target"][0]; by[i] += x[i] * t["target"][1]
    F = solve3(S, bx) + solve3(S, by)
    ferr = [math.hypot((scr(*t["raw"], F)[0] - t["target"][0]) * W_MM, (scr(*t["raw"], F)[1] - t["target"][1]) * H_MM) for t in R["taps"]]
    corners = [scr(u, v, F) for u in (0, 1) for v in (0, 1)]
    xs, ys = [c[0] for c in corners], [c[1] for c in corners]
    print("suggested fit (NOT applied): %s" % " ".join("%.4f" % f for f in F))
    print("  fit error mean %.1f mm, max %.1f mm; digitizer extent on screen x %.3f..%.3f, y %.3f..%.3f%s" % (
        sum(ferr) / len(ferr), max(ferr), min(xs), max(xs), min(ys), max(ys),
        "" if min(xs) <= 0.005 and max(xs) >= 0.995 and min(ys) <= 0.005 and max(ys) >= 0.995
        else "  <- would make an edge UNREACHABLE: do not use as is"))
json.dump(R, open("/tmp/duo-touch-calib-%s.json" % OUT, "w"), indent=1)
time.sleep(4); app.terminate()
