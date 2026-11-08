#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# One installable kernel update: vmlinuz.efi + duo.dtb + initramfs.cpio.gz + the postmarketOS module set of the SAME
# build, with MD5SUMS and RELEASE. On the phone: `duo-install kernel <bundle.tar>` (modules first, then the ESP with
# the old set kept as *.prev). The initramfs holds no firmware; it does hold the builder's SSH key (do not publish a
# bundle made with your key - make-initramfs.sh takes the key as an argument).
# usage: make-kernel-bundle.sh <dir with vmlinuz.efi duo.dtb initramfs.cpio.gz duo-mods-<release>.tar.gz> <out.tar>
set -e
D=$1; OUT=$2
[ -d "$D" ] && [ -n "$OUT" ] || { echo "usage: $0 <dir> <out.tar>"; exit 1; }
M=$(ls $D/duo-mods-*.tar.gz 2>/dev/null | head -1); [ -n "$M" ] || { echo "no duo-mods-<release>.tar.gz in $D"; exit 1; }
REL=$(basename $M .tar.gz | sed 's/^duo-mods-//')
for f in vmlinuz.efi duo.dtb initramfs.cpio.gz; do [ -s $D/$f ] || { echo "missing $D/$f"; exit 1; }; done
W=$(mktemp -d); chmod 755 $W
cp $D/vmlinuz.efi $D/duo.dtb $D/initramfs.cpio.gz $M $W/; echo "$REL" > $W/RELEASE
(cd $W && md5sum vmlinuz.efi duo.dtb initramfs.cpio.gz duo-mods-$REL.tar.gz RELEASE > MD5SUMS)
(cd $W && tar --owner=0 --group=0 -cf - vmlinuz.efi duo.dtb initramfs.cpio.gz duo-mods-$REL.tar.gz RELEASE MD5SUMS) > "$OUT"
rm -rf $W
echo "kernel bundle $REL -> $OUT ($(( $(stat -c %s "$OUT") / 1048576 )) MB)"
