#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Pack the modules a kernel build needs on the Duo into a small cpio ("test-extra.gz") with the SAME paths the default
# initramfs uses (lib/duo/...). Passed as a 2nd initrd (initrd=/duo/test-extra.gz in the one-shot args), the EFI stub
# appends it after the default initramfs, so these .ko files replace the old ones - a new kernel can be boot-tested
# without a second full initramfs on the 256 MiB ESP. imx351 (still out of tree) is built against the same build.
# usage (WSL root): pack-test-modules.sh <repo> <build-dir> <src-tree> <default-initramfs.cpio.gz> <out-dir>
# also writes <out-dir>/duo-mods-<release>.tar.gz, the same set for postmarketOS (copy it to artifacts/local/ for prepare)
set -e
REPO=$1; B=$2; S=$3; IRD=$4; OUT=$5; L=$REPO/tools/linux
mkdir -p $OUT; T=$(mktemp -d)
zcat $IRD | cpio -it 2>/dev/null | grep -E '\.ko$' > $T/list
# modules the default initramfs does not carry yet (new drivers): EXTRA_MODS="lib/duo/x.ko ..." (default: IPA, mobile data)
for e in ${EXTRA_MODS-lib/duo/ipa.ko}; do grep -qx "$e" $T/list || echo "$e" >> $T/list; done
# imx351 out of tree against this build (local register header, never committed)
# (artifacts/local = the repo's local-only folder; from a .claude/worktrees/<name> checkout: the main checkout's)
AL=$REPO/artifacts/local
[ -d $AL ] || AL=$REPO/../../../artifacts/local
[ -d $AL ] || AL="$(git -C $REPO rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../artifacts/local"
H=${CAMX_HEADER:-$AL/camx/imx351-camx-regs-modes.h}
[ -f $H ] || { echo "no $H (device-derived, local only; set CAMX_HEADER)"; exit 1; }
mkdir -p $T/imx; cp $L/drivers/imx351/imx351.c $L/drivers/imx351/Makefile $T/imx/; cp $H $T/imx/imx351-camx-regs.h
sed -i 's/\r$//' $T/imx/imx351.c $T/imx/Makefile
make -C $B ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- M=$T/imx modules > $T/imx.log 2>&1 || { tail $T/imx.log; exit 1; }
N=0; MISS=""
while read p; do
  n=$(basename $p)
  if [ $n = imx351.ko ]; then f=$T/imx/imx351.ko; else f=$(find $B -name $n -path '*/drivers/*' -o -name $n -path '*/sound/*' | head -1); fi
  if [ -z "$f" ]; then MISS="$MISS $n"; continue; fi
  mkdir -p $T/root/$(dirname $p); cp $f $T/root/$p; N=$((N+1))
done < $T/list
[ -z "$MISS" ] || { echo "MISSING in the build:$MISS"; exit 1; }
# INIT=1: the repo's current /init too (tests an init change in the same one-shot)
if [ "${INIT:-0}" = 1 ]; then tr -d '\r' < $L/initramfs/init > $T/root/init; chmod 755 $T/root/init; echo "with /init"; fi
# the speaker-tuning generator (/init runs it: makes the DSP tuning from the phone's own ACDB; no vendor data here)
mkdir -p $T/root/lib/duo/audio-tuning
for f in acdb-dump.py acdb-cal.py acdb-topologies.py duo-speaker-tuning.sh; do
  tr -d '\r' < $L/audio-tuning/$f > $T/root/lib/duo/audio-tuning/$f; chmod 755 $T/root/lib/duo/audio-tuning/$f
done
V=$(cat $B/include/config/kernel.release)
for k in $(find $T/root -name '*.ko'); do m=$(modinfo -F vermagic $k | cut -d' ' -f1); [ "$m" = "$V" ] || { echo "vermagic $m != $V: $k"; exit 1; }; done
(cd $T/root && find lib $( [ -f init ] && echo init ) | cpio -o -H newc -R 0:0 2>/dev/null) | gzip -9 > $OUT/test-extra.gz	# paths only, never "."
cp $B/arch/arm64/boot/vmlinuz.efi $OUT/vmlinuz.efi
echo "$N modules for $V -> $OUT/test-extra.gz ($(du -k $OUT/test-extra.gz | cut -f1) KB), vmlinuz.efi $(du -k $OUT/vmlinuz.efi | cut -f1) KB"
md5sum $OUT/test-extra.gz $OUT/vmlinuz.efi
# the same modules for postmarketOS: duo-mods-<release>.tar.gz (duo-pmos-prepare.sh unpacks it to /lib/duo/<release>/,
# which duo-hw / duo-charger load first) + qcom-pon (power key; pmOS has no initramfs copy of it). Paths only, root-owned.
P=$(find $B -name qcom-pon.ko -path '*/drivers/*' | head -1); [ -n "$P" ] || { echo "qcom-pon.ko missing in $B"; exit 1; }
cp $P $T/root/lib/duo/qcom-pon.ko
(cd $T/root/lib/duo && tar --owner=0 --group=0 -czf $OUT/duo-mods-$V.tar.gz $(ls))
echo "pmOS set: $OUT/duo-mods-$V.tar.gz ($(tar -tzf $OUT/duo-mods-$V.tar.gz | grep -c '\.ko$') modules)"
rm -rf $T
