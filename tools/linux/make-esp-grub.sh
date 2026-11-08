#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Build an ESP payload that boots mainline Linux through the WOA-Project UEFI (no Android ABL in the path):
#   EFI/Boot/bootaa64.efi = standalone GRUB (Ubuntu grub-efi-arm64-bin modules). Its embedded config only
#   loads /duo/grub.cfg from the ESP, so boot options can be edited as text — even from the running Linux.
#   /duo/grub.cfg (generated here):
#     0 "Linux (Duo)"  -> chainload /duo/Image (kernel EFI stub) with dtb= initrd= (default, 5 s)
#       (GRUB 2.06's own arm64 "linux" loader crashed: Synchronous Exception at an odd address)
#     1 "Windows"      -> chainload /EFI/Microsoft/Boot/bootmgfw.efi
# Needs the Secure-Boot-OFF UEFI (unsigned GRUB). Install/restore from TWRP or from the Linux shell: see INSTALL.md step 4.
# usage (WSL root): make-esp-grub.sh <out-dir> [linux-tree=/root/linux] [initramfs=/root/duo-initramfs.cpio.gz] [extra cmdline]
set -e
OUT=$1; K=${2:-/root/linux}; RD=${3:-/root/duo-initramfs.cpio.gz}; EXTRA=$4
MODS=/root/grub-arm64/x/usr/lib/grub/arm64-efi
rm -rf "$OUT"; mkdir -p "$OUT/EFI/Boot" "$OUT/duo"
cp $K/arch/arm64/boot/Image "$OUT/duo/Image"
cp $K/arch/arm64/boot/dts/qcom/sm8150-microsoft-surface-duo.dtb "$OUT/duo/duo.dtb"
cp "$RD" "$OUT/duo/initramfs.cpio.gz"
cat > "$OUT/duo/grub.cfg" <<CFG
set timeout=5
set default=0
# optional register dump while the UEFI display is still up (tools/linux/grub-regdump.py)
if [ -f /duo/regdump.cfg ]; then source /duo/regdump.cfg; fi
menuentry "Linux (Duo)" {
  search --no-floppy --file --set=root /duo/Image
  echo "chainloading kernel EFI stub (it loads dtb + initrd itself)..."
  chainloader /duo/Image dtb=/duo/duo.dtb initrd=/duo/initramfs.cpio.gz rdinit=/init clk_ignore_unused pd_ignore_unused console=tty0 loglevel=7 panic=10 $EXTRA
}
menuentry "Windows" {
  search --no-floppy --file --set=root /EFI/Microsoft/Boot/bootmgfw.efi
  chainloader /EFI/Microsoft/Boot/bootmgfw.efi
}
CFG
cat > /root/grub-embed.cfg <<'CFG'
insmod part_gpt
insmod fat
insmod efi_gop
search --no-floppy --file --set=root /duo/grub.cfg
configfile /duo/grub.cfg
CFG
grub-mkstandalone -O arm64-efi -d $MODS -o "$OUT/EFI/Boot/bootaa64.efi" \
  --modules="part_gpt fat search search_fs_file linux fdt chain normal configfile echo efi_gop gzio ls memrw loadenv test" \
  "boot/grub/grub.cfg=/root/grub-embed.cfg"
cp "$OUT/duo/grub.cfg" /root/grub-duo.cfg
ls -la "$OUT/EFI/Boot" "$OUT/duo"
