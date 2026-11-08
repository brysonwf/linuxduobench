#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0-or-later
"""GNOME Snapshot 48 (aperture/src/utils.rs best_mode): preferred aspect ratio + an exact-ratio rounding fix (2026-11-07).

1. Rounding bug: a size counts as "optimal ratio" when `width == (height as f32 * 16/9) as i32`. In f32, 1080 * 16/9 =
   1919.9999 -> 1919, so 1920x1080 (and 1600x900) never qualified: Snapshot streamed 1280x720 on every camera that
   offers more. Now f64 + round().
2. SNAPSHOT_PREFERRED_RATIO=W:H (default 16:9, upstream behaviour): the Surface Duo's screen is 3:4 = the sensor's 4:3
   mode turned upright (Android's photo framing). With 4:3 the best size up to 1080 rows is 1400x1050, which fills the
   portrait screen instead of a 16:9 band.
usage: snapshot-preferred-ratio.py <snapshot-source-dir>   (idempotent)
"""
import sys

f = sys.argv[1] + "/aperture/src/utils.rs"
s = open(f).read()
vf = sys.argv[1] + "/aperture/src/viewfinder.rs"
v = open(vf).read()
if "SNAPSHOT_VIEWFINDER_COVER" in v:
    print("snapshot ratio patch: already applied"); sys.exit(0)
if "SNAPSHOT_PREFERRED_RATIO" in s:
    sys.exit("snapshot ratio patch: an older version is applied - start from a fresh source tree")
# 3. SNAPSHOT_VIEWFINDER_COVER=1: the preview fills the viewfinder and crops the overflow (Android's camera fills the
#    screen; with Phosh's bars the window is a bit taller than 3:4, so "contain" left thin black side bands, 2026-11-07).
#    Only the preview - the photo is the full frame.
anchor = "            self.picture.set_vexpand(true);\n"
if v.count(anchor) != 1:
    sys.exit("snapshot ratio patch: viewfinder anchor not found")
v = v.replace(anchor, anchor +
              "            // Surface Duo patch: SNAPSHOT_VIEWFINDER_COVER=1 = fill the viewfinder, crop the overflow\n"
              "            if std::env::var(\"SNAPSHOT_VIEWFINDER_COVER\").is_ok_and(|v| v == \"1\") {\n"
              "                self.picture.set_content_fit(gtk::ContentFit::Cover);\n"
              "            }\n")
open(vf, "w").write(v)
edits = [
    ("        const OPTIMAL_RATIO: f32 = 16.0 / 9.0;\n",
     "        // Surface Duo patch: SNAPSHOT_PREFERRED_RATIO=W:H (default 16:9); f64 + round() so 1920x1080 counts as 16:9\n"
     "        let optimal_ratio: f64 = std::env::var(\"SNAPSHOT_PREFERRED_RATIO\")\n"
     "            .ok()\n"
     "            .and_then(|v| {\n"
     "                let (w, h) = v.split_once(':')?;\n"
     "                Some(w.trim().parse::<f64>().ok()? / h.trim().parse::<f64>().ok()?)\n"
     "            })\n"
     "            .filter(|r| r.is_finite() && *r > 0.0)\n"
     "            .unwrap_or(16.0 / 9.0);\n"),
    ("            let max_width = (height as f32 * OPTIMAL_RATIO).ceil() as i32;\n",
     "            let max_width = (height as f64 * optimal_ratio).ceil() as i32;\n"
     "            // SNAPSHOT_WIDTH_ALIGN=N (default 1): skip widths that are not a multiple of N. On the Duo the GPU soft\n"
     "            // ISP pads RGBA rows to 256 bytes (1400 px -> 5632-byte rows) and the viewfinder sink ignores the padded\n"
     "            // stride (streaks, 2026-11-07), so 64 keeps every row tight.\n"
     "            let align: i32 = std::env::var(\"SNAPSHOT_WIDTH_ALIGN\")\n"
     "                .ok()\n"
     "                .and_then(|v| v.parse().ok())\n"
     "                .filter(|a: &i32| *a > 0)\n"
     "                .unwrap_or(1);\n"
     "            if width % align != 0 {\n"
     "                continue;\n"
     "            }\n"),
    ("                if width == (height as f32 * OPTIMAL_RATIO) as i32 {\n",
     "                if width == (height as f64 * optimal_ratio).round() as i32 {\n"),
]
for old, new in edits:
    if s.count(old) != 1:
        sys.exit("snapshot ratio patch: anchor not found once: " + old.strip()[:60])
    s = s.replace(old, new)
open(f, "w").write(s)
print("snapshot ratio patch: applied")
