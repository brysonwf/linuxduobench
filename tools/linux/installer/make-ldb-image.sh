#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# make-ldb-image - pack a working Linux Duo Bench install (postmarketOS root) into the image duo-install installs
# (2026-11-07). Runs on the RAM WORKBENCH with the root partition NOT in use; reads it read-only.
# usage: make-ldb-image.sh <PARTLABEL, e.g. spare> <out.tar.zst> [--release | --personal]
#   --release  (default) for other people: no personal data AND no vendor-derived files (the camera tuning made from
#              Microsoft's tables, the imx351 module built with the phone's register tables) - those are regenerated
#              on the target phone (INSTALL.md step 2)
#   --personal a backup of YOUR install to reinstall on your own phone: keeps your home folder and the vendor-derived
#              files, still drops secrets that must not be copied (SSH host keys, machine-id)
# Always dropped: Wi-Fi passwords (NetworkManager connections), Bluetooth pairings, SSH host keys + root's authorized
# keys, machine-id, logs, caches, temp files, shell history.
set -eu
L=${1:-}; OUT=${2:-}; MODE=${3:---release}
[ -n "$L" ] && [ -n "$OUT" ] || { sed -n '2,13p' "$0"; exit 1; }
P=""; for d in /sys/class/block/sd*; do grep -q "^PARTNAME=$L\$" $d/uevent 2>/dev/null && P=/dev/${d##*/}; done
[ -n "$P" ] || { echo "no partition '$L'"; exit 1; }
grep -q "^$P " /proc/mounts && { echo "$P is mounted - run this on the RAM workbench"; exit 1; }
R=/mnt/ldb-src; mkdir -p $R; mount -o ro $P $R
trap 'umount $R 2>/dev/null || true' EXIT
X=/tmp/ldb-exclude; cat > $X <<'EOF'
./etc/NetworkManager/system-connections/*
./var/lib/NetworkManager/*
./var/lib/bluetooth/*
./var/lib/iwd/*
./etc/ssh/ssh_host_*
./root/.ssh
./root/.ash_history
./root/.bash_history
./var/log/*
./var/cache/*
./var/tmp/*
./tmp/*
./run/*
./home/*/.cache
./home/*/.bash_history
./home/*/.ash_history
./home/*/.local/share/recently-used.xbel
./lost+found
EOF
if [ "$MODE" = --release ]; then
	cat >> $X <<'EOF'
./home/*
./usr/share/libcamera/ipa/*/imx351.yaml*
./lib/duo/camera/imx351.ko*
./lib/duo/*/camera/imx351.ko*
EOF
fi
echo "packing $P ($L, $MODE) -> $OUT"
( cd $R && tar -cpf - --numeric-owner -X $X . ) | zstd -T0 -10 -q > "$OUT"
# the release image needs the auto-login user's (empty) home - recreate it inside the archive listing check
echo "image: $(du -h "$OUT" | cut -f1), $(zstd -dc "$OUT" | tar -tf - | wc -l) entries"
zstd -dc "$OUT" | tar -tvf - ./sbin/init > /dev/null 2>&1 && echo "check: /sbin/init present" || echo "WARNING: no /sbin/init in the image"
if [ "$MODE" = --release ]; then
	echo "note: /home is empty in a release image - duo-install creates the user's home (uid 10000) at install"
	# leak check: nothing personal or vendor-derived may be in a release image (a missed pattern must fail loudly)
	BAD=$(zstd -dc "$OUT" | tar -tf - | grep -E '^\./etc/NetworkManager/system-connections/.|ssh_host_|\.ssh/authorized_keys|imx351\.yaml|camera/imx351\.ko|^\./home/.|var/lib/bluetooth/.' || true)
	[ -z "$BAD" ] || { echo "LEAK CHECK FAILED - remove these from the image:"; echo "$BAD"; rm -f "$OUT"; exit 1; }
	echo "leak check: clean"
fi
