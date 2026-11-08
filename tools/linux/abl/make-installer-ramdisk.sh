#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Make the INSTALLER ramdisk: a slim copy of the workbench initramfs that the phone's own bootloader (ABL) accepts as
# the ramdisk of a `fastboot boot` image (ABL refuses ~52 MB; this is ~15 MB), so a phone without a "linux" partition
# (stock Android layout) can boot it and run duo-install over USB (docs/research/workbench/no-windows-layout.md).
# It keeps: busybox, dropbear (SSH), the USB gadget, our panel + touch + charger modules, sgdisk / mkfs / e2fsck / zstd,
# duo-install, /init. It drops: ALL firmware (so it holds no proprietary files), Python, camera / video / sound / modem /
# Bluetooth / Wi-Fi pieces. Boot it with the installer command line (INSTALLER_CMDLINE below) so /init skips them.
# usage (WSL root): make-installer-ramdisk.sh <workbench-initramfs.cpio.gz> <out.cpio.gz> <ssh-pubkey>
set -e
IN=$1; OUT=$2; KEY=$3
[ -s "$IN" ] && [ -n "$OUT" ] && [ -s "$KEY" ] || { echo "usage: $0 <workbench-initramfs.cpio.gz> <out.cpio.gz> <ssh-pubkey>"; exit 1; }
grep -qE '^(ssh-|ecdsa-)' "$KEY" || { echo "$KEY is not an SSH public key"; exit 1; }
H=$(cd "$(dirname "$0")" && pwd); DI=$H/../installer/duo-install.sh
[ -s "$DI" ] || { echo "no $DI"; exit 1; }
KEY=$(readlink -f "$KEY"); OUT=$(readlink -f "$OUT")
W=$(mktemp -d); chmod 755 $W; cd $W
zcat "$IN" | cpio -idm --quiet 2>/dev/null
B=$(du -sm . | cut -f1)
rm -rf lib/firmware usr/lib/python3* usr/lib/libpython3* usr/share/misc/magic.mgc \
  lib/duo/camera lib/duo/venus lib/duo/snd-soc-*.ko lib/duo/da7280.ko lib/duo/leds-qcom-flash.ko lib/duo/led-class-flash.ko \
  usr/lib/libqmi* usr/lib/libmbim* usr/lib/libqrtr* usr/bin/qmicli usr/bin/mbimcli usr/bin/rmtfs usr/bin/tqftpserv \
  usr/lib/bluetooth usr/bin/bluetoothctl usr/bin/btmgmt sbin/wpa_supplicant usr/sbin/wpa_supplicant usr/sbin/iw \
  usr/lib/libasound* usr/share/alsa usr/bin/aplay usr/bin/arecord usr/bin/amixer usr/bin/speaker-test \
  usr/lib/libfftw3* usr/bin/hexagonrpcd usr/lib/libssc* usr/share/sensors usr/lib/girepository-1.0 \
  usr/share/man usr/share/doc usr/share/locale usr/share/zoneinfo
# the installer itself (LF line endings, executable)
mkdir -p usr/sbin; tr -d '\r' < "$DI" > usr/sbin/duo-install; chmod 755 usr/sbin/duo-install	# on an ssh session's PATH
# the user's own key only (never the builder's)
mkdir -p root/.ssh; cp "$KEY" root/.ssh/authorized_keys; chmod 700 root/.ssh; chmod 600 root/.ssh/authorized_keys
# every binary the installer runs must still find its libraries
miss=0
for b in bin/busybox usr/sbin/dropbear usr/bin/sgdisk sbin/mkfs.vfat sbin/mkfs.ext4 sbin/e2fsck usr/bin/zstd; do
  [ -e "$b" ] || continue
  file -L "$b" | grep -q ELF || continue
  for l in $(readelf -d "$b" 2>/dev/null | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p'); do
    [ -e lib/$l ] || [ -e usr/lib/$l ] || { echo "MISSING $l (needed by $b)"; miss=1; }
  done
done
for b in usr/sbin/dropbear usr/bin/sgdisk sbin/mkfs.ext4 sbin/e2fsck usr/bin/zstd; do [ -e "$b" ] || { echo "MISSING $b"; miss=1; }; done
[ -x usr/sbin/duo-install ] || { echo "MISSING duo-install"; miss=1; }
[ -d lib/firmware ] && { echo "firmware left in the ramdisk"; miss=1; }
[ $miss = 0 ] || { cd /; rm -rf $W; exit 1; }
# archive real paths only (never "." - it would set the root's mode), owned by root
find . -mindepth 1 | sed 's|^\./||' | LC_ALL=C sort | cpio -o -H newc -R 0:0 --quiet | gzip -9 > "$OUT"
A=$(du -sm . | cut -f1); cd /; rm -rf $W
echo "installer ramdisk: $B MB -> $A MB unpacked, $(( $(stat -c %s "$OUT") / 1048576 )) MB gz -> $OUT"
echo "INSTALLER_CMDLINE: duo.wifi=0 duo.sensors=0 duo.nobt=1 duo.nolpm=1 duo.nocamera=1 duo.novenus=1 duo.nosound=1 duo.nohaptics=1"
