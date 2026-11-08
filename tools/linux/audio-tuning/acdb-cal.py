#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""List the ADSP calibration a Qualcomm "QCMSNDDB" ACDB file holds for one device (docs/research/workbench/
adsp-calibration.md): which DSP modules/params Android would program and the size of each parameter block.
Table layout (reverse-engineered 2026-11-07 on the Surface Duo's own files):
  AGIILUT0  device (COPP) cal: rows of u32 [acdb_dev_id, sample_rate, app_type, cdft_off, cdot_off]
  AFEILUT0  AFE port cal:      rows of u32 [acdb_dev_id, sample_rate, cdft_off, cdot_off]
  AVIILUT0  volume-step cal:   rows of u32 [acdb_dev_id, app_type, vol_index, cdft_off, cdot_off]
  xxxxCDFT  at cdft_off: u32 count, then count x [module_id, instance, param_id]
  xxxxCDOT  at cdot_off: u32 count, then count x [offset into DATAPOOL]
  DATAPOOL  at offset: u32 size, then the parameter payload
usage: acdb-cal.py <file.acdb> <acdb_dev_id> [sample_rate=48000] [app_type=0x11130] [--dump DIR]
  --dump writes each parameter block as DIR/<table>-<module>-<instance>-<param>.bin (keep it local: vendor data)
"""
import os, struct, sys

def chunks(d):
    off, c = 32, {}
    while off + 12 <= len(d):
        t = d[off:off + 8].decode().strip(); (n,) = struct.unpack_from("<I", d, off + 8)
        c[t] = d[off + 12: off + 12 + n]; off += 12 + n
    return c

def rows(b, w):
    (cnt,) = struct.unpack_from("<I", b, 0)
    return [struct.unpack_from("<%dI" % w, b, 4 + i * w * 4) for i in range(cnt)]

def entries(c, prefix, cdft_off, cdot_off):
    ft, ot, pool = c[prefix + "CDFT"], c[prefix + "CDOT"], c["DATAPOOL"]
    (n,) = struct.unpack_from("<I", ft, cdft_off)
    (m,) = struct.unpack_from("<I", ot, cdot_off)
    out = []
    for i in range(n):
        mod, inst, par = struct.unpack_from("<III", ft, cdft_off + 4 + 12 * i)
        po = struct.unpack_from("<I", ot, cdot_off + 4 + 4 * i)[0] if i < m else None
        blob = b""
        if po is not None and po + 4 <= len(pool):
            (sz,) = struct.unpack_from("<I", pool, po); blob = pool[po + 4: po + 4 + sz]
        out.append((mod, inst, par, blob))
    return out

a = [x for x in sys.argv[1:] if not x.startswith("--")]
dump = sys.argv[sys.argv.index("--dump") + 1] if "--dump" in sys.argv else None
if dump: a = [x for x in a if x != dump]
f, dev = a[0], int(a[1], 0)
rate = int(a[2], 0) if len(a) > 2 else 48000
app = int(a[3], 0) if len(a) > 3 else 0x11130
c = chunks(open(f, "rb").read())

def show(name, prefix, sel, w, offs):
    hits = [r for r in rows(c[prefix + "LUT0"], w) if sel(r)]
    print("== %s: %d matching rows" % (name, len(hits)))
    for r in hits[:1]:
        cf, co = offs(r)
        for mod, inst, par, blob in entries(c, prefix, cf, co):
            print("   module 0x%08x inst %d param 0x%08x  %5d bytes  %s" % (mod, inst, par, len(blob), blob[:16].hex(" ")))
            if dump:
                os.makedirs(dump, exist_ok=True)
                open("%s/%s-%08x-%d-%08x.bin" % (dump, prefix, mod, inst, par), "wb").write(blob)

show("device (COPP) dev %d rate %d app 0x%x" % (dev, rate, app), "AGII",
     lambda r: r[0] == dev and r[1] == rate and r[2] == app, 5, lambda r: (r[3], r[4]))
show("AFE port dev %d rate %d" % (dev, rate), "AFEI", lambda r: r[0] == dev and r[1] == rate, 4, lambda r: (r[2], r[3]))
show("volume step 0 dev %d app 0x%x" % (dev, app), "AVII",
     lambda r: r[0] == dev and r[1] == app and r[2] == 0, 5, lambda r: (r[3], r[4]))
