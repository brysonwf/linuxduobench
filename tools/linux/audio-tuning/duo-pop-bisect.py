#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# ON the phone: which speaker-path mixer write pops? The phone's mics record (HiFi profile) while each control is
# switched off and back on, 1.5 s apart, (A) with the sink idle and (B) during a silent stream. Every write gets an
# uptime stamp; the recording's start latency is fitted by aligning the loud windows with the write times.
import array, math, os, subprocess, time, wave
ENV = dict(os.environ, XDG_RUNTIME_DIR="/run/user/10000")
up = lambda: float(open("/proc/uptime").read().split()[0])
def amx(name, val): subprocess.run(["amixer", "-q", "-c", "1", "cset", "name=%s" % name, str(val)], check=True)
def get(name):
    out = subprocess.run(["amixer", "-c", "1", "cget", "name=%s" % name], capture_output=True, text=True).stdout
    v = [l.split("values=")[1] for l in out.splitlines() if ": values=" in l]   # NOT the "| dBscale...mute=" line
    return v[0].split(",")[0] if v else "?"
CTL = ["SpkrLeft DAC Switch", "SpkrLeft BOOST Switch", "SpkrLeft COMP Switch", "SpkrLeft PA Volume", "RX7 Digital Volume", "COMP7 Switch"]
# the UCM HiFi/Speaker values; refuse to run (and never "restore" anything else) if the card is not in that state
orig = {"SpkrLeft DAC Switch": "on", "SpkrLeft BOOST Switch": "on", "SpkrLeft COMP Switch": "on",
        "SpkrLeft PA Volume": "12", "RX7 Digital Volume": "84", "COMP7 Switch": "on"}
now = {c: get(c) for c in CTL}; print("now", now)
if now != orig: raise SystemExit("card not in the UCM speaker state - not touching it")
def offval(c): return "off" if orig[c] in ("on", "off") else 0

with wave.open("/tmp/sil22.wav", "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000); w.writeframes(bytes(4 * 48000 * 22))
os.chmod("/tmp/sil22.wav", 0o644)
rec = "/tmp/bisect.wav"
t_launch = up()
r = subprocess.Popen(["su", "user", "-c", "timeout -s INT 47 pw-record --target alsa_input.platform-sound.HiFi__Mic__source --rate 48000 --channels 2 --format s16 " + rec], env=ENV)
time.sleep(2.5)
marks = []
def phase(tag):
    for c in CTL:
        marks.append(("%s %s off" % (tag, c), up())); amx(c, offval(c)); time.sleep(1.5)
        marks.append(("%s %s on" % (tag, c), up())); amx(c, orig[c]); time.sleep(1.5)
phase("A")
p = subprocess.Popen(["su", "user", "-c", "pw-play --target duo_speaker_tuned /tmp/sil22.wav"], env=ENV)
time.sleep(2.0)
phase("B")
p.wait(); r.wait()
for c in CTL: amx(c, orig[c])
print("restored ok" if all(get(c) == orig[c] for c in CTL) else "RESTORE MISMATCH %s" % {c: get(c) for c in CTL})

with wave.open(rec) as w:
    a = array.array("h", w.readframes(w.getnframes())); ch = w.getnchannels()
N = 480 * ch                                                            # 10 ms windows
pk = [max(abs(x) for x in a[i:i + N]) or 1 for i in range(0, len(a) - N, N)]
db = [20 * math.log10(v / 32768) for v in pk]
floor = sorted(db)[len(db) // 2]
loud = [i for i, d in enumerate(db) if d > floor + 15]
# fit: recording sample 0 is at uptime t_launch + L; choose L (0..1.5 s) with most loud windows within 0.3 s after a write
best = (0, 0.0)
for Lc in range(0, 151):
    L = Lc / 100.0; hits = 0
    for i in loud:
        t = t_launch + L + i * 0.01
        if any(0 <= t - m < 0.3 for _, m in marks): hits += 1
    best = max(best, (hits, L))
L = best[1]
print("floor %.1f dBFS; %d loud windows; start latency fit L=%.2f s (%d loud windows fall right after writes)" % (floor, len(loud), L, best[0]))
def peak_in(t1, t2):
    i1 = int((t1 - t_launch - L) / 0.01); i2 = int((t2 - t_launch - L) / 0.01)
    seg = db[max(0, i1):max(0, i2)]
    return max(seg) if seg else float("nan")
print("%-34s  %s  %s" % ("write", "peak 0..0.3 s after", "(quiet gap 0.8..1.4 s after)"))
for name, m in marks:
    print("%-34s  %6.1f dBFS  (+%4.1f dB)     %6.1f dBFS" % (name, peak_in(m, m + 0.3), peak_in(m, m + 0.3) - floor, peak_in(m + 0.8, m + 1.4)))
