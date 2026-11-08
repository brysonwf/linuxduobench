#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# (WSL root) Build the ABL stage-1 ramdisk: busybox + musl loader taken from a workbench initramfs, plus abl-stage1/init.
# usage: [EXTRA="file ..."] build.sh <workbench-initramfs.cpio.gz> <out.cpio.gz>
# EXTRA files are baked into /abl-extra; stage 1 copies them into the full root (e.g. the modem hardware MBN - on the ABL
# boot path later UFS reads can stall, 2026-11-05)
set -e
IN=$1; OUT=$2; H=$(cd "$(dirname "$0")" && pwd); W=$(mktemp -d)
mkdir -p $W/full $W/s1/bin $W/s1/lib $W/s1/proc $W/s1/sys $W/s1/dev $W/s1/mnt $W/s1/newroot
cd $W/full && zcat "$IN" | cpio -idm --quiet bin/busybox 'lib/ld-musl-*' 2>/dev/null || true
cp -L $W/full/bin/busybox $W/s1/bin/; cp -L $W/full/lib/ld-musl-* $W/s1/lib/
for a in sh mount umount mkdir sleep seq grep cat zcat cpio switch_root devmem echo cp; do ln -sf busybox $W/s1/bin/$a; done
tr -d '\r' < $H/init > $W/s1/init; chmod 755 $W/s1/init
if [ -n "$EXTRA" ]; then mkdir -p $W/s1/abl-extra; for f in $EXTRA; do cp "$f" $W/s1/abl-extra/; done; fi
cd $W/s1 && find . | sort | cpio -o -H newc --quiet | gzip -9 > "$OUT"
ls -la "$OUT"; rm -rf $W
