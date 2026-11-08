#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""Find colour correction matrices in a Qualcomm CamX tuned-data binary (com.qti.tuned.<sensor>.bin, the phone's own
proprietary Chromatix tuning - read locally, never commit it or the output). Android parity item 2 (2026-11-07).
A CCM = 9 consecutive float32 (row-major 3x3) where each row sums to ~1.0 (white stays white) and the diagonal is
the largest term (> 1). Prints offset, the matrix, and nearby small integers / floats that may be the colour
temperature (CCT) the matrix belongs to.
usage: python3 -I chromatix-ccm-scan.py <tuned.bin> [max=40]"""
import struct, sys
d = open(sys.argv[1], 'rb').read(); mx = int(sys.argv[2]) if len(sys.argv) > 2 else 40
n = (len(d) - 36) // 4; found = []; seen = set()
for off in range(0, len(d) - 36, 4):
    v = struct.unpack_from('<9f', d, off)
    if any(x != x or abs(x) > 4 for x in v): continue           # NaN / out of range
    rows = [v[0:3], v[3:6], v[6:9]]
    if not all(abs(sum(r) - 1.0) < 0.03 for r in rows): continue
    if not all(rows[i][i] > 1.05 and rows[i][i] >= max(abs(x) for x in rows[i]) for i in range(3)): continue
    if any(abs(x) < 1e-6 for x in v): continue                  # identity-like padding
    key = tuple(round(x, 3) for x in v)
    if key in seen: continue
    seen.add(key)
    # look around for a CCT-looking value (uint32 or float 2000..8000) within 64 bytes before
    cct = []
    for b in range(max(0, off - 64), off, 4):
        u = struct.unpack_from('<I', d, b)[0]; f = struct.unpack_from('<f', d, b)[0]
        if 1800 <= u <= 9000: cct.append(('u32@-%d' % (off - b), u))
        elif 1800 <= f <= 9000: cct.append(('f32@-%d' % (off - b), round(f)))
    found.append((off, rows, cct))
if '--yaml' in sys.argv:
    # The FIRST run of consecutive matrices (72-byte stride) = the normal-light set; each entry is preceded by its CCT
    # range (start, end floats); use the range middle (or the single value) as libcamera's 'ct'. Output = a complete
    # libcamera 0.7 simple-IPA tuning file (vendor-derived numbers: write it to the phone / artifacts/local only).
    def ct_of(f):
        vals = [c[1] for c in f[2][-2:]]
        return int(sum(vals) / len(vals)) if vals else 5000
    run = [found[0]]
    for f in found[1:]:
        # contiguous AND rising colour temperature; a drop = the next set (the second set = low-light variant)
        if f[0] - run[-1][0] == 72 and ct_of(f) > ct_of(run[-1]): run.append(f)
        else: break
    print('# GENERATED locally by camera/chromatix-ccm-scan.py --yaml from the phone\'s own com.qti.tuned.sony_imx351.bin')
    print('# (Android parity item 2) - vendor-derived values: never commit this file.')
    print('%YAML 1.1\n---\nversion: 1\nalgorithms:\n  - BlackLevel:\n  - Awb:\n  - Ccm:\n      ccms:')
    for off, rows, cct in run:
        vals = [c[1] for c in cct[-2:]]
        ct = int(sum(vals) / len(vals)) if vals else 5000
        print('        - ct: %d' % ct)
        print('          ccm: [ %s ]' % ',\n                 '.join(', '.join('%.4f' % x for x in r) for r in rows))
    print('  - Adjust:\n  - Agc:\n...')
    sys.exit(0)
for off, rows, cct in found[:mx]:
    print('0x%07x  %s   cct? %s' % (off, ' | '.join(' '.join('%6.3f' % x for x in r) for r in rows), cct[-3:]))
print('%d distinct CCM-shaped matrices' % len(found))
