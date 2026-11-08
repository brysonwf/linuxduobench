#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
# Shape of a transient: 2 ms envelope + zero-crossing rate (a speaker pop = low ZCR thump decaying in tens of ms;
# speech/typing = high ZCR, syllable rhythm). usage: popshape.py <wav> <start HH:MM:SS.mmm> <at HH:MM:SS.mmm> [secs]
import array, math, sys
def sec(s): h, m, x = s.split(":"); return int(h) * 3600 + int(m) * 60 + float(x)
raw = open(sys.argv[1], "rb").read(); i = raw.find(b"data"); a = array.array("h"); a.frombytes(raw[i + 8:len(raw) - (len(raw) - i - 8) % 2])
R = 48000; off = sec(sys.argv[3]) - sec(sys.argv[2]); L = float(sys.argv[4]) if len(sys.argv) > 4 else 0.6
s0 = int((off - 0.1) * R); s1 = int((off + L) * R); x = a[s0:s1]
W = R // 500   # 2 ms
for j in range(0, len(x) - W, W * 5):   # print every 10 ms
    seg = x[j:j + W * 5]; pk = max(abs(v) for v in seg) or 1
    zc = sum(1 for k in range(1, len(seg)) if (seg[k - 1] < 0) != (seg[k] < 0))
    mean = sum(seg) / len(seg)
    print("%+.3f s  %6.1f dBFS  zcr %5d Hz  dc %+6d  %s" % (j / R - 0.1, 20 * math.log10(pk / 32768), zc * 100 // 2, int(mean), "#" * max(0, int(60 + 20 * math.log10(pk / 32768)) // 2)))
