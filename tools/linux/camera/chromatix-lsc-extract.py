#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Extract Android's lens-shading tables from the phone's own Chromatix tuning (com.qti.tuned.sony_imx351.bin) ->
JSON for libcamera's soft-ISP LSC (Android parity item 2, 2026-11-07). Vendor-derived output: local only.
Layout (decoded 2026-11-07, see chromatix-lsc-scan.py): blocks of 4 illuminant groups; each group = a header whose
bytes before the first mesh hold float CCT start / end (f32 at -16 and -8: e.g. 3800/4200, 5800/7500), then
4 meshes of 13x17 float32 gains in the order R, Gr, Gb, B, 888 bytes apart (884 data + 4). Centre ~1.0, corners
3.1-4.0 on the Duo's lens. The FIRST block is taken (the file repeats it per sensor configuration).
Output: {"rows":13,"cols":17,"sets":[{"ct":K,"r":[..],"g":[..],"b":[..]}]} with g = (Gr+Gb)/2, row-major.
--yaml N: libcamera tuning snippet resampled (bilinear) to an N x N grid (the softisp LSC series' kLscGridSize).
usage: python3 -I chromatix-lsc-extract.py <tuned.bin> [--yaml N]"""
import json, struct, sys
d = open(sys.argv[1], 'rb').read(); R, C = 13, 17; N = R * C

def is_mesh(off):
    v = struct.unpack_from('<%df' % N, d, off)
    if not all(0.8 <= x <= 8 for x in v): return False
    ce = v[(R // 2) * C + C // 2]; co = (v[0] + v[C - 1] + v[N - C] + v[N - 1]) / 4
    return ce <= min(v) * 1.15 and co > ce * 1.3

first = next(o for o in range(0, len(d) - 4 * N, 4) if is_mesh(o))
sets, off = [], first
for g in range(4):
    lo, hi = struct.unpack_from('<f', d, off - 16)[0], struct.unpack_from('<f', d, off - 8)[0]
    # the lowest group is open-ended ("1 .. 2500"): use its upper bound
    ct = round((lo + hi) / 2) if 1000 < lo < 20000 and 1000 < hi < 20000 else round(hi) if 1000 < hi < 20000 else None
    m = []
    for c in range(4):
        assert is_mesh(off), 'mesh %d of group %d not at 0x%x' % (c, g, off)
        m.append(struct.unpack_from('<%df' % N, d, off)); off += 888
    sets.append({'ct': ct, 'ct_range': [round(lo), round(hi)], 'r': list(m[0]),
                 'g': [(a + b) / 2 for a, b in zip(m[1], m[2])], 'b': list(m[3])})
    off += 16                                                   # next group: 16 more bytes of header
if '--yaml' not in sys.argv:
    print(json.dumps({'rows': R, 'cols': C, 'sets': sets})); sys.exit(0)

G = int(sys.argv[sys.argv.index('--yaml') + 1])
def resample(v):
    out = []
    for y in range(G):
        fy = y * (R - 1) / (G - 1); y0 = int(fy); y1 = min(y0 + 1, R - 1); wy = fy - y0
        for x in range(G):
            fx = x * (C - 1) / (G - 1); x0 = int(fx); x1 = min(x0 + 1, C - 1); wx = fx - x0
            a = v[y0 * C + x0] * (1 - wx) + v[y0 * C + x1] * wx; b = v[y1 * C + x0] * (1 - wx) + v[y1 * C + x1] * wx
            out.append(a * (1 - wy) + b * wy)
    return out
print('# GENERATED locally by camera/chromatix-lsc-extract.py from the phone\'s own tuning - never commit')
print('  - Lsc:\n      sets:')
for s in sets:
    print('        - ct: %d' % (s['ct'] or 5000))
    for k in 'rgb':
        # libipa TABLE LSC stores QUANTIZED values (libipa/lsc.h: "Tabular LSC tables already store quantized
        # values"): softisp = UQ<2,6>, 1.0 = 64, max 255 (3.98). Plain floats (1.0) became gain 1/64 = a dark image.
        print('          %s: [ %s ]' % (k, ', '.join('%d' % min(255, round(x * 64)) for x in resample(s[k]))))
