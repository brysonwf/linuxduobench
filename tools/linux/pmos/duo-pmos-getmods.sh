#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Collect OUR kernel modules for the postmarketOS install (2026-11-06): the default initramfs's lib/duo (camera, venus +
# media core, sound card, haptics, charger) plus qcom-pon (power key) from the kernel tree -> artifacts/local/duo-mods,
# which duo-pmos-prepare.sh copies to /lib/duo on sda11 and duo-hw loads. Rerun after every kernel/initramfs change
# (modules must match the running kernel's vermagic). Our own builds of GPL code; no vendor firmware in here.
# usage (WSL root): duo-pmos-getmods.sh <repo> [initramfs=<repo>/artifacts/local/known-good/initramfs.cpio.gz] [ktree=/root/linux]
set -e
REPO=$1; IRD=${2:-$REPO/artifacts/local/known-good/initramfs.cpio.gz}; K=${3:-/root/linux}
O=$REPO/artifacts/local/duo-mods; W=$(mktemp -d)
cd $W; zcat "$IRD" | cpio -idm --quiet 'lib/duo/*'
mkdir -p $O; cp -r lib/duo/* $O/
cp $K/drivers/power/reset/qcom-pon.ko $O/
echo "vermagic: $(modinfo -F vermagic $O/qcom-pon.ko)"
find $O -name '*.ko' | sed "s|$O/||" | sort | tr '\n' ' '; echo
rm -rf $W
