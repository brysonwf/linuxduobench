#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Measure the Surface Duo speaker's frequency response with its own microphones (2026-11-07, speaker tuning).

Plays an exponential sine sweep (Farina) through the default sink while recording the default source (DMIC2/DMIC3),
then deconvolves: the impulse response's spectrum = speaker * acoustic path * mic response. On a phone the mics sit a
few cm from the speaker, so treat it as a rough curve: good for broad resonances, the usable bass limit and big dips -
not for fine EQ. Prints the smoothed response in 1/3-octave bands (dB, relative to the 1-4 kHz average).
usage (on the phone, as the session user): duo-speaker-measure.py [seconds=4] [level=0.25]
  --play [seconds] [level]          only play the sweep (record it with an outside mic, e.g. the PC's webcam)
  --analyze <rec.wav> [seconds]     deconvolve a recording made elsewhere (48 kHz, any channel count)
"""
import math, subprocess, sys, wave, struct, os
import numpy as np

MODE = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1].startswith("--") else ""
A = sys.argv[2:] if MODE else sys.argv[1:]
REC_IN = A.pop(0) if MODE == "--analyze" else None
T = float(A[0]) if len(A) > 0 else 4.0
LVL = float(A[1]) if len(A) > 1 else 0.25
FS, F1, F2 = 48000, 80.0, 18000.0
t = np.arange(int(T * FS)) / FS
K = T / math.log(F2 / F1)
sweep = np.sin(2 * math.pi * F1 * K * (np.exp(t / K) - 1))
fade = int(0.01 * FS); sweep[:fade] *= np.linspace(0, 1, fade); sweep[-fade:] *= np.linspace(1, 0, fade)
pad = np.zeros(int(0.8 * FS))
play = np.concatenate([pad, LVL * sweep, pad])
inv = sweep[::-1] * np.exp(-t / K)                       # inverse filter (Farina), amplitude-compensated

def wav_write(path, x, ch=1):
    w = wave.open(path, "wb"); w.setnchannels(ch); w.setsampwidth(2); w.setframerate(FS)
    w.writeframes((np.clip(x, -1, 1) * 32767).astype("<i2").tobytes()); w.close()

wav_write("/tmp/sweep.wav", play)
if MODE == "--play":
    subprocess.run(["pw-play", "/tmp/sweep.wav"], check=True); sys.exit(0)
rec = REC_IN or "/tmp/sweep-rec.wav"
if not REC_IN:
    r = subprocess.Popen(["pw-record", "--rate", str(FS), "--channels", "2", "--format", "s16", rec])
    import time; time.sleep(0.6)
    subprocess.run(["pw-play", "/tmp/sweep.wav"], check=True)
    time.sleep(0.4); r.terminate(); r.wait()
w = wave.open(rec); y = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(float) / 32768
y = y.reshape(-1, w.getnchannels())
if w.getframerate() != FS:
    print("WARNING: recording is %d Hz, expected %d" % (w.getframerate(), FS))
if not REC_IN and np.std(y[:, 0] - y[:, 1]) < 1e-4:
    print("WARNING: both channels identical - not the real microphones (check the default source)")
m = y.mean(axis=1)
print("recorded %.1f s, peak %.1f dBFS" % (len(m) / FS, 20 * math.log10(max(1e-9, np.max(np.abs(m))))))
n = 1 << int(math.ceil(math.log2(len(m) + len(inv))))
ir = np.fft.irfft(np.fft.rfft(m, n) * np.fft.rfft(inv, n), n)
k = int(np.argmax(np.abs(ir)))
ir = ir[max(0, k - int(0.002 * FS)): k + int(0.05 * FS)]             # 50 ms window: direct sound + early part
H = np.abs(np.fft.rfft(ir * np.hanning(len(ir)), 1 << 15)); f = np.fft.rfftfreq(1 << 15, 1 / FS)
db = 20 * np.log10(H + 1e-12)
ref = db[(f >= 1000) & (f <= 4000)].mean()
bands = [100 * 2 ** (i / 3) for i in range(0, 23)]                    # 100 Hz .. ~16 kHz, 1/3 octave
print("band_Hz dB_rel")
for c in bands:
    sel = (f >= c / 2 ** (1 / 6)) & (f < c * 2 ** (1 / 6))
    if sel.any():
        print("%6.0f %6.1f" % (c, db[sel].mean() - ref))
