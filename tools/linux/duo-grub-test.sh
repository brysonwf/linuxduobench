#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Run ON the Duo workbench: arm a ONE-SHOT boot of the GRUB "TEST" entry (--id test) with extra kernel arguments, then
# reset. The arguments are written into that entry's own chainloader line on the ESP (a GRUB variable read from
# grubenv came through empty, 2026-11-03), and /duo/grubenv gets next_entry=test. GRUB boots it once and clears
# next_entry, so the next reset is the normal default again (self-healing). The default entry is never edited.
# usage: [DTB=test.dtb] [IMAGE=test.efi INITRD=test-initramfs.gz] duo-grub-test.sh "<kernel args>" [--no-reset]
#   DTB=<name> makes the one-shot entry load /duo/<name> instead of duo.dtb (one-shot DT tests; default DTB untouched)
A="$1"; E=/mnt/esp; C=$E/duo/grub.cfg
case "$A" in *'|'*|*'\'*) echo "args must not contain | or \\"; exit 1;; esac
mkdir -p $E; mountpoint -q $E || mount -t vfat /dev/sda7 $E || exit 1
grep -q '^menuentry "Duo workbench - TEST' $C || { echo "no TEST entry in $C"; umount $E; exit 1; }
# the TEST entry's chainloader line ends with a marker "#TESTARGS"; everything between consoleblank=0 and it = args
sed -i "/^menuentry \"Duo workbench - TEST/,/^}/ s|consoleblank=0 .*#TESTARGS\$|consoleblank=0 $A #TESTARGS|" $C
D=${DTB:-duo.dtb}; IM=${IMAGE:-vmlinuz.efi}; RD=${INITRD:-initramfs.cpio.gz}
for f in "$D" "$IM" "$RD"; do case "$f" in */*|*' '*) echo "DTB/IMAGE/INITRD must be plain file names"; umount $E; exit 1;; esac
  [ -f "$E/duo/$f" ] || { echo "no /duo/$f"; umount $E; exit 1; }; done
# IMAGE=<file> / INITRD=<file> (2026-11-04): a ONE-SHOT KERNEL - e.g. a compressed vmlinuz.efi (~22 MB, CONFIG_EFI_ZBOOT)
# + a test initramfs next to the default files on the ESP; the default Image/initramfs are never touched
sed -i "/^menuentry \"Duo workbench - TEST/,/^}/ { s|dtb=/duo/[^ ]*|dtb=/duo/$D|; s|chainloader /duo/[^ ]*|chainloader /duo/$IM|; s|initrd=/duo/[^ ]*|initrd=/duo/$RD|; }" $C
# the TEST entry's POSITION counted from grub.cfg (our GRUB ignored ids in next_entry, 2026-11-07)
N=$(grep '^menuentry ' $C | grep -n -- '--id test' | cut -d: -f1); N=$((N - 1))
H=$(printf '# GRUB Environment Block\nnext_entry=%s\n' $N)
{ printf '%s\n' "$H"; head -c $((1024 - ${#H} - 1)) /dev/zero | tr '\0' '#'; } > $E/duo/grubenv
echo "grubenv: $(wc -c < $E/duo/grubenv) bytes"; sync; umount $E
# READ BACK from a fresh mount (2026-11-06): three one-shots fell back to entry 0 because the grub.cfg rewrite was
# lost while the grubenv arm survived (GRUB then failed on a stale TEST entry). Mismatch = disarm, no reset.
sync; mount -t vfat /dev/sda7 $E || exit 1
L=$(sed -n '/^menuentry "Duo workbench - TEST/,/^}/p' $C | grep chainloader)
case "$L" in *"chainloader /duo/$IM dtb=/duo/$D initrd=/duo/$RD "*"consoleblank=0 $A #TESTARGS"*)
  echo "TEST entry verified: image $IM, dtb $D, initrd $RD, args: $A";;
*) echo "TEST entry NOT as requested - disarmed: $L"
   H=$(printf '# GRUB Environment Block\nnext_entry=\n')
   { printf '%s\n' "$H"; head -c $((1024 - ${#H} - 1)) /dev/zero | tr '\0' '#'; } > $E/duo/grubenv
   sync; umount $E; exit 1;;
esac
umount $E
[ "$2" = --no-reset ] || { (sleep 1; devmem 0x0c264000 w 0) >/dev/null 2>&1 & echo "reset in 1 s"; }
