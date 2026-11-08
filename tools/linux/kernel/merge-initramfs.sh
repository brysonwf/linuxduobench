#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Make a full default initramfs from a base one + an overlay cpio (pack-test-modules.sh's test-extra.gz: the new kernel's
# lib/duo modules, optionally /init) - the overlay's files replace the base's. Used to promote a one-shot-tested kernel:
# the default boot then needs no overlay initrd. Checks root's SSH key survived (an empty one locks SSH out).
# usage (WSL root): merge-initramfs.sh <base.cpio.gz> <overlay.cpio.gz> <out.cpio.gz>
set -e
B=$1; X=$2; OUT=$3; T=$(mktemp -d); chmod 755 $T	# the archive's "." = the initramfs root: 755, not mktemp's 700
cd $T; zcat $B | cpio -idm --quiet; zcat $X | cpio -idmu --quiet
[ -s root/.ssh/authorized_keys ] || { echo "root/.ssh/authorized_keys missing or empty - refusing"; exit 1; }
V=$(modinfo -F vermagic lib/duo/panel-microsoft-surface-duo.ko | cut -d' ' -f1)
for k in $(find lib/duo -name '*.ko'); do m=$(modinfo -F vermagic $k | cut -d' ' -f1); [ "$m" = "$V" ] || { echo "mixed vermagic: $k $m vs $V"; exit 1; }; done
find . | LC_ALL=C sort | cpio -o -H newc --quiet | gzip -9 > $OUT
echo "$(find lib/duo -name '*.ko' | wc -l) modules ($V), init $(md5sum < init | cut -c1-8) -> $OUT ($(du -k $OUT | cut -f1) KB)"
md5sum $OUT; cd /; rm -rf $T
