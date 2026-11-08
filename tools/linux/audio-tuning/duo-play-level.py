#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""How loud does a sound come out of the Duo speaker? Plays each file while the phone's own mics record, and prints the
recorded level during playback vs the room before it (2026-11-07: an objective check instead of asking a listener).
usage (session user): duo-play-level.py <player: paplay|pw-play> <file> [<player> <file> ...]
"""
import subprocess, sys, time, wave, math
import numpy as np

def level(player, f):
    rec = "/tmp/lvl.wav"
    r = subprocess.Popen(["pw-record", "--rate", "48000", "--channels", "2", "--format", "s16", rec])
    time.sleep(1.0)
    t0 = time.time(); subprocess.run([player, f], check=False); dur = time.time() - t0
    time.sleep(1.5); r.terminate(); r.wait()
    w = wave.open(rec); y = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(float).reshape(-1, 2).mean(axis=1) / 32768
    fs = 48000; quiet = y[int(0.1 * fs):int(0.8 * fs)]
    loud = y[int(1.0 * fs):]
    win = int(0.05 * fs)
    rms = [math.sqrt(np.mean(loud[i:i + win] ** 2)) for i in range(0, len(loud) - win, win)]
    db = lambda v: 20 * math.log10(max(v, 1e-9))
    return db(math.sqrt(np.mean(quiet ** 2))), db(max(rms)), dur

args = sys.argv[1:]
for i in range(0, len(args), 2):
    room, peak, dur = level(args[i], args[i + 1])
    print("%-8s %-60s room %6.1f dB  loudest 50 ms %6.1f dB  (+%.1f dB, player ran %.1f s)" % (args[i], args[i + 1][-60:], room, peak, peak - room, dur))
