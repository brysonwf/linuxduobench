#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# duo-install - install / repair Linux Duo Bench on its OWN partition (2026-11-07, request: "i want our linux build to be
# a build that installs on it's own partition -- can we have an installer that allows fixing the parition?").
# Runs on the RAM workbench: nothing from the disk is in use there, so partitions can be changed, formatted and checked.
#
#   duo-install status                       what is where (read-only): GPT, the LDB partition, its health, ESP + GRUB
#   duo-install partition --use <PARTLABEL>  take over an existing partition (renamed to linuxduobench)
#   duo-install partition --new <SIZE>       make a new partition in free space at the end of the disk (e.g. 15G)
#   duo-install partition --esp [SIZE]       make an EFI system partition (stock Android layout has none; untested)
#   duo-install install <image.tar.zst> [--key <ssh.pub>]   format linuxduobench (ext4), unpack the image, boot entry
#   duo-install repair                       fsck, fix / modes + owners, /dev/null, boot entry; then status
#   duo-install kernel <bundle.tar>          update the kernel: modules into /lib/duo/<release>, then the ESP (*.prev kept)
#   duo-install backup-gpt | restore-gpt <file>   GPT backup on the ESP (/duo/gpt/) / put one back
#
# Every change backs up the GPT to the ESP first and asks you to TYPE the partition's name. Refuses system/firmware
# partitions, Windows (NTFS) and the ESP. Set DUO_YES=1 to skip the typing (scripts; you have been warned).
set -u
DISK=/dev/sda; LABEL=${LDB_LABEL:-linuxduobench}; ESPMNT=/mnt/esp; T=/mnt/ldb   # LDB_LABEL=spare: an older install
PROTECT="EFIESP esp boot_a boot_b vbmeta_a vbmeta_b dtbo_a dtbo_b modem_a modem_b persist misc metadata frp super vendor_a
         vendor_b system_a system_b xbl_a xbl_b abl_a abl_b tz_a tz_b fsg modemst1 modemst2 fsc ssd keystore userdata win"
say() { echo "duo-install: $*"; }
die() { echo "duo-install: ERROR: $*" >&2; exit 1; }

partdev() {   # PARTLABEL -> /dev/sdXN  (LDB_DEV=<device> overrides the LDB partition: tests on a loop device)
	[ "$1" = "$LABEL" ] && [ -n "${LDB_DEV:-}" ] && { echo "$LDB_DEV"; return 0; }
	for d in /sys/class/block/sd*; do grep -q "^PARTNAME=$1\$" $d/uevent 2>/dev/null && { echo /dev/${d##*/}; return 0; }; done
	return 1
}
partnum() { cat /sys/class/block/${1##*/}/partition; }
confirm() {   # confirm <word> <what>
	[ "${DUO_YES:-0}" = 1 ] && return 0
	printf 'duo-install: %s\n  type "%s" to continue: ' "$2" "$1"; read -r a; [ "$a" = "$1" ] || die "not confirmed"
}
has_esp() {   # none on a stock (Android-layout) phone; DUO_NOESP=1 = act as if (tests)
	[ "${DUO_NOESP:-0}" = 1 ] && return 1
	partdev EFIESP > /dev/null || partdev esp > /dev/null
}
esp_mount() {
	mountpoint -q $ESPMNT && return 0
	mkdir -p $ESPMNT; E=$(partdev EFIESP || partdev esp) || die "no ESP partition"
	mount -t vfat $E $ESPMNT || die "cannot mount the ESP"
}
backup_gpt() {
	if ! has_esp; then   # stock layout, booted by ABL (installer ramdisk): the backup lives in RAM - copy it off first
		mkdir -p /tmp/duo-gpt; F=/tmp/duo-gpt/gpt-$(date +%Y%m%d-%H%M%S).bin
		sgdisk --backup=$F $DISK > /dev/null || die "GPT backup failed"
		say "GPT backed up to $F (RAM only - no ESP). Copy it to your PC NOW:"
		say "  scp -O root@169.254.66.1:$F ."
		confirm copied "the GPT backup is safe on your PC"
		return 0
	fi
	esp_mount; mkdir -p $ESPMNT/duo/gpt; F=$ESPMNT/duo/gpt/gpt-$(date +%Y%m%d-%H%M%S).bin
	sgdisk --backup=$F $DISK > /dev/null || die "GPT backup failed"; sync; say "GPT backed up to ESP:${F#$ESPMNT}"
}
rereadpt() { blockdev --rereadpt $DISK 2>/dev/null || partprobe $DISK 2>/dev/null || true; sleep 1; mdev -s 2>/dev/null; true; }

status() {
	echo "== disk $DISK"; sgdisk -p $DISK 2>/dev/null | sed -n '/^Number/,$p'
	echo "== $(sgdisk -p $DISK 2>/dev/null | grep -i 'total free space' | sed 's/^ *//')"
	P=$(partdev $LABEL) || { echo "== no partition named '$LABEL' (use: duo-install partition --use <name> | --new <size>)"; return 0; }
	echo "== $LABEL = $P ($(( $(cat /sys/class/block/${P##*/}/size) / 2048 )) MiB), $(blkid -o export $P | grep -E '^(TYPE|LABEL)=' | tr '\n' ' ')"
	if mountpoint -q $T || grep -q "^$P " /proc/mounts; then echo "   mounted - fsck skipped"
	elif blkid -o value -s TYPE $P | grep -q ext4; then e2fsck -n $P > /tmp/ldb-fsck.log 2>&1 && echo "   filesystem: clean" || echo "   filesystem: NEEDS REPAIR (duo-install repair) - $(tail -1 /tmp/ldb-fsck.log)"
		mkdir -p $T; mount -o ro $P $T 2>/dev/null && { echo "   root: $(cat $T/etc/os-release 2>/dev/null | grep ^PRETTY | cut -d= -f2), / mode $(stat -c %a $T), init $( [ -x $T/sbin/init ] && echo ok || echo MISSING)"; umount $T; }
	fi
	has_esp || { echo "== no ESP: boot path = the phone's bootloader (fastboot boot an ABL image with duo.root=$LABEL)"; return 0; }
	esp_mount; echo "== ESP boot files: $(cd $ESPMNT/duo 2>/dev/null && ls vmlinuz.efi initramfs.cpio.gz duo.dtb grub.cfg 2>/dev/null | tr '\n' ' ')"
	grep -q "duo.root=$LABEL" $ESPMNT/duo/grub.cfg 2>/dev/null && echo "   GRUB entry for $LABEL: yes" || echo "   GRUB entry for $LABEL: MISSING (install/repair adds it)"
}

partition() {
	case "${1:-}" in
	--use) N=${2:-}; [ -n "$N" ] || die "partition --use <PARTLABEL>"
		for p in $PROTECT; do [ "$N" = "$p" ] && die "'$N' is a system/firmware partition - refused"; done
		P=$(partdev "$N") || die "no partition named '$N'"
		case "$(blkid -o value -s TYPE $P 2>/dev/null)" in ntfs|vfat|exfat) die "$N holds $(blkid -o value -s TYPE $P) - refused (Windows/ESP)";; esac
		grep -q "^$P " /proc/mounts && die "$N is mounted"
		confirm "$N" "partition $N ($P, $(( $(cat /sys/class/block/${P##*/}/size) / 2048 )) MiB) becomes '$LABEL' - its CONTENT IS LOST at install"
		backup_gpt; sgdisk -c $(partnum $P):$LABEL -t $(partnum $P):8300 $DISK > /dev/null || die "rename failed"; rereadpt
		say "$P is now '$LABEL'";;
	--new) S=${2:-}; [ -n "$S" ] || die "partition --new <size, e.g. 15G>"
		partdev $LABEL > /dev/null && die "a '$LABEL' partition already exists"
		confirm new "a new $S partition '$LABEL' in the free space at the end of $DISK"
		backup_gpt; sgdisk -n 0:0:+$S -c 0:$LABEL -t 0:8300 $DISK || die "no room for $S (see status: free space)"; rereadpt
		say "created $(partdev $LABEL)";;
	--esp) S=${2:-256M}   # a stock Android Duo has no ESP (docs/research/workbench/no-windows-layout.md) - UNTESTED
		partdev EFIESP > /dev/null && die "an EFIESP partition already exists"; partdev esp > /dev/null && die "an esp partition already exists"
		confirm esp "a new $S FAT32 EFI system partition 'esp' in the free space of $DISK"
		backup_gpt 2>/dev/null || say "(no ESP yet: GPT backup skipped - make one with sgdisk --backup first)"
		sgdisk -n 0:0:+$S -c 0:esp -t 0:ef00 $DISK || die "no room for $S"; rereadpt
		E=$(partdev esp) || die "new ESP not found"; mkfs.vfat -F 32 -n EFIESP $E > /dev/null || die "mkfs.vfat failed"
		say "created ESP $E (copy GRUB to EFI/Boot/bootaa64.efi and the /duo/ files next)";;
	*) die "partition --use <PARTLABEL> | --new <SIZE> | --esp [SIZE]";;
	esac
}

boot_entry() {   # a GRUB entry that boots the workbench kernel and hands over to the LDB partition
	[ "${LDB_NOBOOT:-0}" = 1 ] && { say "LDB_NOBOOT=1: GRUB entry not touched"; return 0; }
	has_esp || { say "no ESP: no GRUB entry needed - boot it with: fastboot --set-active=a; fastboot boot <ABL image with duo.root=$LABEL duo.dual=1>"; return 0; }
	esp_mount; C=$ESPMNT/duo/grub.cfg; [ -f $C ] || die "no /duo/grub.cfg on the ESP (install the boot files first)"
	grep -q "duo.root=$LABEL" $C && { say "GRUB entry present"; return 0; }
	# (no bootanim.gz: the installed system plays the animation from its own partition)
	L=$(grep -m1 'chainloader /duo/' $C | sed 's/ duo\.[a-z]*=[^ ]*//g; s/ #TESTARGS//; s# initrd=/duo/bootanim.gz##')
	# an encrypted install also loads the unlock tools (crypt.gz) right after the initramfs
	[ -n "${CRYPT:-}" ] && L=$(echo "$L" | sed 's#initrd=/duo/initramfs.cpio.gz#& initrd=/duo/crypt.gz#')
	[ -n "$L" ] || die "no chainloader line to copy in grub.cfg"
	printf 'menuentry "Linux Duo Bench (installed on the %s partition)" --id ldb {\n  search --no-floppy --file --set=root /duo/vmlinuz.efi\n%s duo.root=%s duo.dual=1\n}\n' "$LABEL" "$L" "$LABEL" >> $C
	sync; say "GRUB entry added (boot it once: next_entry=<its position>, see duo-boot-pmos.sh)"
}

fixperms() {   # $1 = mounted root
	R=$1; chmod 755 $R; chown 0:0 $R
	for d in usr usr/share usr/local etc var lib bin sbin; do [ -d $R/$d ] && chown 0:0 $R/$d && chmod 755 $R/$d; done
	[ -c $R/dev/null ] || { rm -f $R/dev/null; mknod -m 666 $R/dev/null c 1 3 2>/dev/null; }
	say "/ = $(stat -c %a $R), /dev/null ok"
}

install_image() {
	I=${1:-}; [ -f "$I" ] || die "install <image.tar.zst> [--key <ssh.pub>] [--encrypt <crypt.gz>]"; shift
	KEY=""; CRYPT=""
	while [ $# -gt 0 ]; do case $1 in
		--key) KEY=${2:-}; shift 2;;
		--encrypt) CRYPT=${2:-}; [ -f "$CRYPT" ] || die "--encrypt <crypt.gz> (tools/linux/crypt/make-crypt-initrd.sh)"; shift 2;;
		*) die "unknown option $1";; esac; done
	P=$(partdev $LABEL) || die "no '$LABEL' partition (duo-install partition ...)"
	grep -q "^$P " /proc/mounts && die "$P is mounted"
	confirm "$LABEL" "FORMAT $P ($LABEL) and install $(basename $I)$([ -n "$CRYPT" ] && echo ' ENCRYPTED (LUKS2)')"
	[ -n "${LDB_DEV:-}" ] || backup_gpt
	DEV=$P
	if [ -n "$CRYPT" ]; then   # OPTIONAL encryption: the tools come from crypt.gz (no "." entry: safe to unpack over /)
		zcat "$CRYPT" | (cd / && cpio -idmu --quiet 2>/dev/null); command -v cryptsetup > /dev/null || die "crypt.gz has no cryptsetup"
		say "LUKS2 format of $P - choose the passphrase you will type on the unlock screen at every boot:"
		VP=""; [ -t 0 ] && VP=--verify-passphrase   # (passphrase verification needs a terminal)
		cryptsetup luksFormat --type luks2 -q $VP $P || die "luksFormat failed"
		cryptsetup open $P root || die "cannot open the new LUKS container"; DEV=/dev/mapper/root
	fi
	mkfs.ext4 -F -q -L $LABEL $DEV || die "mkfs failed"
	mkdir -p $T; mount $DEV $T || die "mount failed"
	say "unpacking $(basename $I) ..."; zstd -dc "$I" | tar -xpf - -C $T --numeric-owner || { umount $T; die "unpack failed"; }
	fixperms $T
	# a release image has an empty /home (make-ldb-image.sh --release): the auto-login user (pmOS uid 10000) needs one
	U=$(awk -F: '$3==10000{print $1}' $T/etc/passwd 2>/dev/null)
	if [ -n "$U" ] && [ ! -d $T/home/$U ]; then mkdir -p $T/home/$U; chown 10000:10000 $T/home/$U; chmod 700 $T/home/$U; say "created /home/$U"; fi
	[ -n "$KEY" ] && { mkdir -p $T/root/.ssh; cat "$KEY" >> $T/root/.ssh/authorized_keys; chmod 700 $T/root/.ssh; chmod 600 $T/root/.ssh/authorized_keys; say "SSH key added for root"; }
	: > $T/etc/machine-id; [ -x $T/sbin/init ] || { umount $T; die "the image has no /sbin/init"; }
	sync; umount $T
	if [ -n "$CRYPT" ]; then
		cryptsetup close root
		has_esp && { esp_mount; cp "$CRYPT" $ESPMNT/duo/crypt.gz && sync && say "crypt.gz on the ESP (the unlock screen's tools)"; }
	fi
	boot_entry
	has_esp && say "installed. Boot it from GRUB (entry 'Linux Duo Bench')." || say "installed."
}

repair() {
	P=$(partdev $LABEL) || die "no '$LABEL' partition"; grep -q "^$P " /proc/mounts && die "$P is mounted"
	if [ "$(blkid -o value -s TYPE $P 2>/dev/null)" = crypto_LUKS ]; then   # encrypted: work on the opened mapping
		[ -b /dev/mapper/root ] || die "$P is encrypted: open it first (cryptsetup open $P root), then repair again"
		P=/dev/mapper/root
	fi
	say "fsck $P ..."; e2fsck -fy $P; rc=$?; [ $rc -le 2 ] || say "fsck exit $rc - look at the output above"
	mkdir -p $T; mount $P $T || die "mount failed after fsck"; fixperms $T; sync; umount $T
	boot_entry; status
}

kernel_update() {   # install a kernel bundle (tools/linux/release/make-kernel-bundle.sh): modules first, then the ESP
	B=${1:-}; [ -f "$B" ] || die "kernel <linuxduobench-kernel-<release>.tar>"
	W=/tmp/duo-kernel; rm -rf $W; mkdir -p $W; tar -xf "$B" -C $W || die "cannot unpack $B"
	(cd $W && md5sum -c MD5SUMS > /dev/null) || die "bundle checksums do not match"
	REL=$(cat $W/RELEASE); [ -n "$REL" ] || die "no RELEASE in the bundle"
	# 1. modules into the installed system (where its services load them from: /lib/duo/<release>/)
	if [ "$(cat /etc/os-release 2>/dev/null | grep -c postmarketOS)" -gt 0 ] && [ -d /lib/duo ]; then R=""
	else P=$(partdev $LABEL) || die "no '$LABEL' partition"; mkdir -p $T; mountpoint -q $T || mount $P $T || die "mount failed"; R=$T; fi
	mkdir -p $R/lib/duo/$REL; tar -xzf $W/duo-mods-$REL.tar.gz -C $R/lib/duo/$REL || die "modules unpack failed"
	chown -R 0:0 $R/lib/duo/$REL; say "modules: $(find $R/lib/duo/$REL -name '*.ko' | wc -l) in /lib/duo/$REL"
	[ -n "$R" ] && { sync; umount $T; }
	# 2. boot files on the ESP, the old set kept as *.prev (one step back: rename them back)
	has_esp || { say "no ESP: put vmlinuz.efi/duo.dtb/initramfs into an ABL image instead (abl/make-abl-image.sh)"; return 0; }
	esp_mount; E=$ESPMNT/duo
	need=$(( ($(stat -c %s $W/vmlinuz.efi) + $(stat -c %s $W/initramfs.cpio.gz) + $(stat -c %s $W/duo.dtb)) / 1024 ))
	rm -f $E/vmlinuz.efi.prev $E/initramfs.cpio.gz.prev $E/duo.dtb.prev $E/test.efi $E/test.dtb $E/test-extra.gz
	free=$(df -k $ESPMNT | awk 'NR==2{print $4}'); [ $free -gt $((need + 2048)) ] || die "ESP: $free KB free, need $need KB"
	for f in vmlinuz.efi duo.dtb initramfs.cpio.gz; do cp $W/$f $E/$f.new; done; sync
	for f in vmlinuz.efi duo.dtb initramfs.cpio.gz; do
		[ "$(md5sum < $E/$f.new)" = "$(md5sum < $W/$f)" ] || die "$f copy on the ESP is damaged (old set untouched)"; done
	for f in vmlinuz.efi duo.dtb initramfs.cpio.gz; do mv $E/$f $E/$f.prev; mv $E/$f.new $E/$f; done; sync
	say "kernel $REL installed (previous set kept as *.prev on the ESP). Reboot to use it."
}

case "${1:-status}" in
	status) status;;
	kernel) shift; kernel_update "$@";;
	partition) shift; partition "$@";;
	install) shift; install_image "$@";;
	repair) repair;;
	backup-gpt) backup_gpt;;
	restore-gpt) F=${2:-}; [ -f "$F" ] || die "restore-gpt <file>"; confirm restore "put the GPT from $F back on $DISK"
		sgdisk --load-backup="$F" $DISK && rereadpt && say "GPT restored";;
	*) sed -n '2,15p' "$0";;
esac
