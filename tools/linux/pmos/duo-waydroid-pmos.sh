#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Android apps on the Duo's postmarketOS with Waydroid (LXC container, no hypervisor; docs/research/35-el2-hyperv.md).
# Needs binderfs (any default kernel since the clean series). Runs from the PC (Git Bash, repo root), phone on pmOS.
#   prepare  apk add waydroid; copy the LineageOS images from the linux partition (/waydroid/images on sda10, put there
#            2026-11-04) to /usr/share/waydroid-extra/images; `waydroid init` offline. Starts nothing Android.
#   start    container service + the user's session + the full UI on the screen. This RUNS the downloaded Android
#            image: the phone's owner starts it (the auto-mode classifier blocks Claude from it).
#   status   container/session state + the last log lines
# usage: sh tools/linux/pmos/duo-waydroid-pmos.sh prepare|start|status
set -e
AL=artifacts/local; [ -d $AL ] || AL="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../artifacts/local"
K=${DUO_KEY:-$AL/duo}; H=root@169.254.66.1
S() { ssh -i "$K" -o ConnectTimeout=5 -o ServerAliveInterval=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR $H "$@"; }
case ${1:-} in
prepare) cat <<'EOF' | S sh
set -e
grep -qw binder /proc/filesystems || { echo "kernel without binderfs"; exit 1; }
command -v waydroid > /dev/null || apk add -q waydroid < /dev/null   # (stdin = this script: apk must not eat it)
I=/usr/share/waydroid-extra/images; mkdir -p $I
if [ ! -s $I/system.img ] || [ ! -s $I/vendor.img ]; then
  P=$(grep -l 'PARTNAME=linux$' /sys/class/block/*/uevent | head -1 | xargs dirname | xargs basename)
  mkdir -p /mnt/ldbl; mountpoint -q /mnt/ldbl || mount -o ro /dev/$P /mnt/ldbl
  [ -s /mnt/ldbl/waydroid/images/system.img ] || { echo "no images on /dev/$P:/waydroid/images"; umount /mnt/ldbl; exit 1; }
  cp /mnt/ldbl/waydroid/images/system.img /mnt/ldbl/waydroid/images/vendor.img $I/; sync; umount /mnt/ldbl
fi
ls -la $I
[ -f /var/lib/waydroid/waydroid.cfg ] || waydroid init -f < /dev/null > /tmp/waydroid-init.log 2>&1 || { tail -5 /tmp/waydroid-init.log; exit 1; }
rc-update add waydroid-container default > /dev/null 2>&1 || true
echo "prepared: $(grep -E '^images_path|^arch' /var/lib/waydroid/waydroid.cfg | tr '\n' ' ')"
EOF
	;;
start) cat <<'EOF' | S sh
P=$(pidof phosh | cut -d' ' -f1); A=$(tr '\0' '\n' < /proc/$P/environ | grep ^DBUS_SESSION_BUS_ADDRESS= | cut -d= -f2-)
W=$(tr '\0' '\n' < /proc/$P/environ | grep ^WAYLAND_DISPLAY= | cut -d= -f2-)
rc-service waydroid-container start
su user -s /bin/sh -c "XDG_RUNTIME_DIR=/run/user/10000 WAYLAND_DISPLAY=$W DBUS_SESSION_BUS_ADDRESS='$A' setsid waydroid session start > /tmp/waydroid-session.log 2>&1 &"
sleep 25
su user -s /bin/sh -c "XDG_RUNTIME_DIR=/run/user/10000 WAYLAND_DISPLAY=$W DBUS_SESSION_BUS_ADDRESS='$A' setsid waydroid show-full-ui > /tmp/waydroid-ui.log 2>&1 &"
sleep 5; waydroid status
EOF
	;;
status) S 'waydroid status 2>&1; tail -5 /tmp/waydroid-session.log 2>/dev/null; tail -10 /var/lib/waydroid/waydroid.log 2>/dev/null';;
*) sed -n '3,10p' "$0"; exit 1;;
esac
