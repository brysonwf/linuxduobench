#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Transients in a mono s16le 48 kHz WAV (raw read: the header may not be final yet), times on the PC clock.
import array, math, sys
path, start = sys.argv[1], sys.argv[2]           # start = "HH:MM:SS.mmm" when ffmpeg began
h, m, s = start.split(":"); t0 = int(h) * 3600 + int(m) * 60 + float(s)
raw = open(path, "rb").read()
i = raw.find(b"data"); a = array.array("h"); a.frombytes(raw[i + 8:len(raw) - (len(raw) - i - 8) % 2])
R = 48000; N = R // 100                            # 10 ms windows
pk = [max(abs(x) for x in a[j:j + N]) or 1 for j in range(0, len(a) - N, N)]
db = [20 * math.log10(p / 32768) for p in pk]
floor = sorted(db)[len(db) // 2]
print("length %.1f s, floor (median 10 ms peak) %.1f dBFS, loudest %.1f dBFS" % (len(a) / R, floor, max(db)))
def clock(sec):
    t = t0 + sec; return "%02d:%02d:%06.3f" % (t // 3600, t % 3600 // 60, t % 60)
thr = floor + float(sys.argv[3] if len(sys.argv) > 3 else 15)
ev = []; k = 0
while k < len(db):
    if db[k] > thr:
        e = k
        while e + 1 < len(db) and db[e + 1] > thr - 6: e += 1
        top = max(range(k, e + 1), key=lambda q: db[q])
        # sharpness: how fast it rises (peak vs the window 20 ms before)
        rise = db[top] - db[max(0, top - 2)]
        ev.append((k * 0.01, (e - k + 1) * 10, db[top], rise)); k = e + 1
    else: k += 1
print("events > floor + %.0f dB:" % (thr - floor))
for t, dur, p, rise in ev:
    print("  %s  (+%6.2f s)  %4d ms  peak %6.1f dBFS (+%.0f dB over floor)  rise %+.0f dB/20ms" % (clock(t), t, dur, p, p - floor, rise))
