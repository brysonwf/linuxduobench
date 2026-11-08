#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Run ON the Duo (workbench or postmarketOS): boot the installed postmarketOS once (GRUB entry --id pmos, tools/linux/grub/
# grub.cfg). Arms next_entry=pmos in /duo/grubenv, reads it back from a fresh mount, then PS_HOLD-resets (2026-11-06).
# The reset after that is the default workbench again. usage: duo-boot-pmos.sh [--no-reset]
E=/mnt/esp; mkdir -p $E; mountpoint -q $E || mount -t vfat /dev/sda7 $E || exit 1
grep -q '^menuentry "postmarketOS.*--id pmos' $E/duo/grub.cfg || { echo "no postmarketOS entry (--id pmos) in $E/duo/grub.cfg"; umount $E; exit 1; }
# the entry's POSITION, counted from grub.cfg now (2026-11-07: our GRUB ignored next_entry=pmos (an id) and booted the
# default) - positions work in any GRUB, and counting them here keeps reordering the menu safe
N=$(grep '^menuentry ' $E/duo/grub.cfg | grep -n -- '--id pmos' | cut -d: -f1); N=$((N - 1))
H=$(printf '# GRUB Environment Block\nnext_entry=%s\n' $N)
{ printf '%s\n' "$H"; head -c $((1024 - ${#H} - 1)) /dev/zero | tr '\0' '#'; } > $E/duo/grubenv
sync; umount $E; mount -t vfat /dev/sda7 $E || exit 1
grep -q "^next_entry=$N\$" $E/duo/grubenv && echo "armed: next boot = postmarketOS" || { echo "arm NOT verified"; umount $E; exit 1; }
umount $E; sync
[ "$1" = --no-reset ] && exit 0
D=$(command -v devmem || echo /usr/local/sbin/devmem); sleep 1; $D 0x0c264000 w 0
