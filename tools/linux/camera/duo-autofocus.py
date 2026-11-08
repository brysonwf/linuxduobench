#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Duo contrast autofocus (2026-11-06) for the IMX351 + DW9800L lens (mainline dw9719 driver, focus_absolute 0..1023).

libcamera's simple pipeline + soft ISP has no AF algorithm, so the lens sat at 0 and every close-up was blurry. A focus
sweep with the torch on (a can at ~15 cm) proved the lens works: sharpness 13.9 at 0, peak 103.2 at 576 (7x).

This daemon rides along with a camera app: while the app streams (PipeWire camera node in use), it reads the same
stream as a second PipeWire client (small grey frames), scores sharpness (gradient energy in the centre) and moves the
lens through the V4L2 subdev control:
  SCAN    coarse sweep 0..1023 (step 64), then fine (+-64, step 16) around the best -> lock there
  WATCH   if sharpness falls below 60 % of the locked value or brightness moves > 25 % and then stays steady for a
          moment (the scene changed and settled), scan again; SIGUSR1 also forces a scan (tap-to-focus hook)
Runs as the session user (groups video for /dev/v4l-subdev*). Camera apps watched: DUO_AF_APPS (default "snapshot").
usage: duo-autofocus.py [--log] [--once]   (--once: one scan with the camera already streaming, print, exit)"""
import fcntl, json, os, signal, struct, subprocess, sys, threading, time
import numpy as np
import gi
gi.require_version("Gst", "1.0")
from gi.repository import Gst, GLib

LOG = "--log" in sys.argv
APPS = os.environ.get("DUO_AF_APPS", "snapshot").split()
W, H = 1280, 720
COARSE, FINE = list(range(0, 1024, 64)) + [1023], 16
LENS_LAT = 0.2                  # s: frames arriving within this time after a lens move are ignored (replaces SETTLE)
SETTLE = 2                      # (unused since LENS_LAT) frames to skip after a lens move (lens settle + pipeline latency; 1 scored the previous
                                # position's frame as the new one -> soft focus, reported 2026-11-07: "doesn't focus well")
FLAT = 1.3                      # a sweep whose best is < 1.3x its worst has no real focus peak
DEFAULT_POS = 300               # lens position used when no sweep ever found a peak (mid-distance)
SETTLE_AE, MIN_GAP = 1.5, 2.0   # s: wait for auto-exposure after stream start; minimum time between refocuses
SWEEP_GAP = 10.0                # s: minimum time between FULL sweeps (the loud 26-move one; it ran every 3 s with a moving
                                # face, reported 2026-11-07: "focus happening too often") - a refocus is normally the local search
CHANGE_S = 0.7                  # s: a scene change must last this long (and hold steady) before a refocus (phones: ~0.5-1 s)
LOCAL = 96                      # a refocus first searches +-LOCAL around the current position (quiet, ~7 moves)
SAMPLES = 2                     # frames averaged per position (dim-room noise; ~4.5 s per scan at 15 fps)
KEEP = 1.15                     # a rescan moves the lens only if its peak beats the current position by 15 %
VIDIOC_S_CTRL = 0xC008561C      # _IOWR('V', 28, struct v4l2_control {u32 id; s32 value})
V4L2_CID_FOCUS_ABSOLUTE = 0x009A090A

def log(*a):
    if LOG: print(time.strftime("%H:%M:%S"), *a, flush=True)

def lens_node():
    for n in sorted(os.listdir("/sys/class/video4linux")):
        try:
            if open("/sys/class/video4linux/%s/name" % n).read().startswith("dw9719"): return "/dev/" + n
        except OSError: pass
    return None

class Lens:
    def __init__(self):
        self.fd, self.pos = None, None
    def open(self):
        n = lens_node()
        if n: self.fd = os.open(n, os.O_RDWR)     # an open subdev keeps the actuator powered
        return self.fd is not None
    def set(self, p):
        p = max(0, min(1023, int(p)))
        fcntl.ioctl(self.fd, VIDIOC_S_CTRL, struct.pack("Ii", V4L2_CID_FOCUS_ABSOLUTE, p))
        self.pos = p
    def close(self):
        if self.fd is not None: os.close(self.fd)
        self.fd = None

def sharpness(g):
    # 2x2 binning first: in a dim room the soft ISP's 22x-gain noise dominated the raw gradient (a flat 12 at every lens
    # position); binning averages noise down 2x while real edges survive. Gradient at 2-pixel spacing for the same reason.
    # 2026-11-07: the frame is 1280x720 now (was 320x180 + 2x2 binning = 1/12 of the sensor width: too coarse to see
    # fine focus, the peak was broad and the lock soft). Centre third, 2x2 box SMOOTHING without decimation (noise down,
    # detail kept).
    c = g[H // 3: 2 * H // 3, W // 3: 2 * W // 3].astype(np.float32)
    c = (c[:-1, :-1] + c[1:, :-1] + c[:-1, 1:] + c[1:, 1:]) / 4
    return float(np.mean((c[:, 2:] - c[:, :-2]) ** 2) + np.mean((c[2:, :] - c[:-2, :]) ** 2)), float(c.mean())

class AF:
    def __init__(self):
        self.lens = Lens(); self.pipe = None; self.frames = []; self.cv = threading.Condition()
        self.force = False; self.fr = None; self.t_sweep = 0.0
        signal.signal(signal.SIGUSR1, lambda *a: setattr(self, "force", True))

    def on_sample(self, sink):
        s = sink.emit("pull-sample"); b = s.get_buffer(); ok, m = b.map(Gst.MapFlags.READ)
        if ok:
            g = np.frombuffer(m.data, dtype=np.uint8)[:W * H].reshape(H, W).copy(); b.unmap(m)
            with self.cv: self.frames.append(sharpness(g)); self.frames = self.frames[-8:]; self.cv.notify()
        return Gst.FlowReturn.OK

    def start(self):
        self.pipe = Gst.parse_launch(
            "pipewiresrc do-timestamp=true ! videoconvert ! videoscale ! "
            "video/x-raw,format=GRAY8,width=%d,height=%d ! appsink name=s emit-signals=true max-buffers=2 drop=true sync=false" % (W, H))
        self.pipe.get_by_name("s").connect("new-sample", self.on_sample)
        self.pipe.set_state(Gst.State.PLAYING)

    def stop(self):
        if self.pipe: self.pipe.set_state(Gst.State.NULL); self.pipe = None
        self.lens.close()

    def next_frame(self, timeout=3.0):
        with self.cv:
            self.frames.clear()
            if not self.cv.wait_for(lambda: self.frames, timeout): return None
            return self.frames[-1]

    def measure(self, p):
        self.lens.set(p); t = time.time()
        # TIME-based settle (2026-11-07: frame-count settling still scored frames exposed at the previous position -
        # sensor exposure + soft ISP + PipeWire add ~100 ms - and the lock landed off the peak, "stays out of focus")
        while time.time() - t < LENS_LAT:
            if self.next_frame() is None: return None
        r = [self.next_frame() for _ in range(SAMPLES)]
        if None in r: return None
        return (sum(x[0] for x in r) / SAMPLES, sum(x[1] for x in r) / SAMPLES)

    def baseline(self, n=5):
        r = [self.next_frame() for _ in range(n)]
        r = [x for x in r if x]
        return (sum(x[0] for x in r) / len(r), self.lens.pos, sum(x[1] for x in r) / len(r)) if r else None

    def scan(self, local=False):
        b = self._local() if local and self.lens.pos is not None else None
        if b is None and local and time.time() - self.t_sweep < SWEEP_GAP:
            return None                            # local search failed, a full sweep ran recently: retry later
        if b is None: b = self._scan(); self.t_sweep = time.time()
        return self.baseline() if b else b         # the reference = typical frames at the lock, not the luckiest one

    def _local(self):
        # refocus near the current position: step +-32 out to +-LOCAL; accept if the peak is inside the window (not at its
        # edge) and clearly a peak; otherwise fall back to the full sweep
        t0 = time.time(); c = self.lens.pos; pts = sorted(set(max(0, min(1023, c + d)) for d in range(-LOCAL, LOCAL + 1, 32)))
        r = []
        for p in pts:
            m = self.measure(p)
            if m is None: return None
            r.append((m[0], p, m[1]))
        best = max(r); worst = min(x[0] for x in r)
        if best[1] in (pts[0], pts[-1]) and best[1] not in (0, 1023) or best[0] < FLAT * worst:
            self.lens.set(c); log("local search inconclusive (peak %d)" % best[1]); return None
        lo, hi = max(0, best[1] - 32), min(1023, best[1] + 32)
        for p in range(lo, hi + 1, FINE):
            m = self.measure(p)
            if m is None: return None
            if m[0] > best[0]: best = (m[0], p, m[1])
        self.lens.set(best[1]); log("local focus %d (sharpness %.1f, %.1f s)" % (best[1], best[0], time.time() - t0))
        return best

    def _scan(self):
        t0 = time.time(); best = (-1, 0, 0); prev = self.lens.pos; lo_s = None
        cur = self.measure(prev) if prev is not None else None
        curve = []
        for p in COARSE:
            m = self.measure(p)
            if m is None: return None
            curve.append("%d:%.0f" % (p, m[0]))
            if p == COARSE[-1]: log("sweep " + " ".join(curve))
            if m[0] > best[0]: best = (m[0], p, m[1])
            lo_s = m[0] if lo_s is None else min(lo_s, m[0])
        if best[0] < FLAT * lo_s:
            # no real peak (too dark / no texture): noise would pick a random position -> keep the previous one
            p = prev if prev is not None else DEFAULT_POS
            self.lens.set(p); log("flat sweep (max %.1f, min %.1f): lens stays at %d" % (best[0], lo_s, p))
            return (best[0], p, best[2])
        lo, hi = max(0, best[1] - 64), min(1023, best[1] + 64)
        for p in range(lo, hi + 1, FINE):
            m = self.measure(p)
            if m is None: return None
            if m[0] > best[0]: best = (m[0], p, m[1])
        if cur and best[1] != prev and best[0] < KEEP * cur[0]:
            self.lens.set(prev); log("rescan peak %d (%.1f) not clearly better than %d (%.1f): stay" % (best[1], best[0], prev, cur[0]))
            return (cur[0], prev, cur[1])
        self.lens.set(best[1])
        log("focus %d (sharpness %.1f, %.1f s)" % (best[1], best[0], time.time() - t0))
        return best

    def run_session(self, once=False):
        if not self.lens.open(): log("no lens subdev"); return
        self.start()
        try:
            time.sleep(SETTLE_AE)
            best = self.scan(); t_scan = time.time()
            if once: print("focus", best); return
            ref = best; t_low = None; steady = 0; last = None; t_ae = time.time()
            while self.app_running():
                f = self.next_frame(2.0)
                if self.fr and time.time() - t_ae > 2: self.fr.from_ae(); t_ae = time.time()
                if f is None or ref is None:
                    if f is not None and time.time() - t_scan > MIN_GAP: ref = self.scan(local=True); t_scan = time.time()
                    continue
                changed = f[0] < 0.6 * ref[0] or abs(f[1] - ref[2]) > 0.4 * max(ref[2], 1)
                t_low = (t_low or time.time()) if changed else None
                steady = steady + 1 if last and abs(f[0] - last[0]) < 0.15 * max(last[0], 1) else 0
                last = f
                if self.force or (t_low and time.time() - t_low > CHANGE_S and steady >= 8 and time.time() - t_scan > MIN_GAP):
                    log("refocus (%s)" % ("request" if self.force else "scene changed"))
                    self.force = False; ref = self.scan(local=True); t_scan = time.time(); t_low = None
        finally:
            self.stop()

    def app_running(self):
        for a in APPS:
            if subprocess.run(["pidof", a], capture_output=True).returncode == 0: return True
        return False

class FrameRate:
    """AUTO FRAME RATE by ambient light (2026-11-06). libcamera reads the sensor's exposure limit only when a stream is
    configured, and its soft AE never changes VBLANK; at 30 fps a dim room tops out at ~33 ms x 22x gain (white paper
    = R/G/B 26/44/45, dark + cyan). VBLANK 14168 (15 fps, 66 ms) gave 52/63/65. So while NO camera app runs, this
    pre-sets VBLANK from the light sensor (iio-sensor-proxy), and the next app start picks it up."""
    VB_30, VB_15 = 6544, 14168
    DIM, BRIGHT = 40.0, 120.0           # lux, with hysteresis
    V4L2_CID_VBLANK = 0x009E0901

    def __init__(self):
        self.proxy, self.vb, self.t = None, None, 0
        # 2026-11-07: OFF unless DUO_AF_LIGHT=1. The PA22A light sensor sends no samples on pmOS, and while this claimed
        # it iio-sensor-proxy's Properties.Get calls hung (auto-rotate state unreadable) - suspected deadlock waiting for
        # a first light sample. The camera's own AE (from_ae) chooses the frame rate instead.
        if os.environ.get("DUO_AF_LIGHT") != "1": return
        try:
            from gi.repository import Gio
            self.proxy = Gio.DBusProxy.new_for_bus_sync(Gio.BusType.SYSTEM, 0, None, "net.hadess.SensorProxy",
                                                        "/net/hadess/SensorProxy", "net.hadess.SensorProxy", None)
            self.proxy.call_sync("ClaimLight", None, 0, 2000, None)
        except Exception as ex:
            log("no light sensor (%s): frame rate stays as it is" % ex); self.proxy = None

    def node(self):
        for n in sorted(os.listdir("/sys/class/video4linux")):
            try:
                if open("/sys/class/video4linux/%s/name" % n).read().startswith("imx351"): return "/dev/" + n
            except OSError: pass

    def sensor_ctrl(self, cid):
        n = self.node()
        if not n: return None
        fd = os.open(n, os.O_RDWR)
        try:
            b = bytearray(struct.pack("Ii", cid, 0))
            fcntl.ioctl(fd, 0xC008561B, b)          # VIDIOC_G_CTRL
            return struct.unpack("Ii", b)[1]
        finally: os.close(fd)

    def from_ae(self):
        """Called while a camera app streams (AE settled): the sensor's own exposure + gain say how dark it is. The light
        sensor read 0 lux under a lamp on pmOS (2026-11-07: ssccli light sends nothing), so this is the main input."""
        try:
            exp, gain = self.sensor_ctrl(0x00980911), self.sensor_ctrl(0x009E0903)   # EXPOSURE, ANALOGUE_GAIN
            vb = self.sensor_ctrl(self.V4L2_CID_VBLANK)
        except OSError: return
        if exp is None or gain is None or vb is None: return
        max_exp = 1080 + vb - 20
        dark = gain >= 900 and exp >= 0.9 * max_exp          # gain ~ 11x+ and exposure at the frame limit
        bright = gain <= 600                                  # < ~2.4x: plenty of light even at 30 fps
        self.ae_vote = self.VB_15 if dark else self.VB_30 if bright else getattr(self, "ae_vote", None)

    def apply_vote(self):
        v = getattr(self, "ae_vote", None)
        if v is None or v == self.vb: return
        try:
            n = self.node(); fd = os.open(n, os.O_RDWR)
            try: fcntl.ioctl(fd, VIDIOC_S_CTRL, struct.pack("Ii", self.V4L2_CID_VBLANK, v))
            finally: os.close(fd)
            self.vb = v; log("camera AE says %s -> next start at %s fps (VBLANK %d)" % (
                "dark" if v == self.VB_15 else "bright", "15" if v == self.VB_15 else "30", v))
        except OSError as ex: log("VBLANK:", ex)

    def tick(self):
        if not self.proxy or time.time() - self.t < 5: return
        self.t = time.time()
        v = self.proxy.get_cached_property("LightLevel")
        if v is None: return
        lux = v.unpack()
        if lux <= 0: return                 # no reading (pmOS: the light sensor sends nothing) - the AE vote decides
        want = self.VB_15 if lux < self.DIM else self.VB_30 if lux > self.BRIGHT else self.vb or self.VB_30
        if want == self.vb: return
        n = self.node()
        if not n: return
        try:
            fd = os.open(n, os.O_RDWR)
            try: fcntl.ioctl(fd, VIDIOC_S_CTRL, struct.pack("Ii", self.V4L2_CID_VBLANK, want))
            finally: os.close(fd)
            self.vb = want; log("light %.0f lux -> camera %s fps (VBLANK %d)" % (lux, "15" if want == self.VB_15 else "30", want))
        except OSError as ex:
            log("VBLANK:", ex)

def camera_running():
    """True once the PipeWire camera node streams. A PipeWire node has ONE format, fixed by the first client: when this
    helper connected first (Snapshot can take > 2 s to open the camera), Snapshot inherited our 1280x720 instead of its
    own choice (2026-11-07). So we connect only after the app's stream runs."""
    try:
        d = json.loads(subprocess.run(["pw-dump"], capture_output=True, text=True, timeout=5).stdout or "[]")
    except Exception:
        return False
    for o in d:
        i = o.get("info") or {}
        if "libcamera_input" in str((i.get("props") or {}).get("node.name", "")) and i.get("state") == "running":
            return True
    return False

def main():
    Gst.init(None)
    af = AF()
    if "--once" in sys.argv:
        af.run_session(once=True); return
    fr = FrameRate(); af.fr = fr
    log("waiting for", APPS)
    while True:
        if af.app_running():
            t0 = time.time()                    # let the app start (and pick the format of) its stream first
            while af.app_running() and not camera_running() and time.time() - t0 < 20:
                time.sleep(0.5)
            log("camera stream %s after %.1f s" % ("running" if camera_running() else "NOT seen", time.time() - t0))
            log("camera app running: autofocus on")
            try: af.run_session()
            except Exception as ex: log("session error:", ex)
            log("camera app gone: autofocus off")
            fr.apply_vote()
        else:
            fr.tick()
        time.sleep(1)

main()
