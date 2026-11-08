#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Install a real Alpine 3.22 system with the Phosh phone stack + the basic apps onto the Duo's spare partition
# (PARTLABEL "spare" = sda11, 14.7 GB ext4, empty before 2026-11-05) - roadmap stage 3, "get this on to a real partition".
# Runs apk ON THE PHONE over its Wi-Fi (join a network first: Phosh quick settings -> Wi-Fi), so every package's install
# scripts and triggers run properly (the RAM overlays skip them). Nothing else on the phone is touched: no format, no
# boot change; re-running only adds/updates packages. The RAM workbench + fastboot core stay as they are.
# usage (Git Bash, repo root): sh tools/linux/desktop/duo-rootfs-install.sh [extra packages...]
# Then: our IMX351 libcamera on top (libcamera-imx351-overlay.tar.gz, local only) - done at the end below.
set -e
K=artifacts/local/duo; H=root@169.254.66.1
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
R=/mnt/duoroot
BASE="alpine-base busybox-openrc openrc eudev dbus seatd upower"
PHONE="phosh phoc squeekboard phosh-mobile-settings adwaita-icon-theme font-dejavu librsvg
  pipewire pipewire-pulse wireplumber gst-plugin-pipewire gst-plugins-good gst-plugins-bad libcamera
  xdg-desktop-portal xdg-desktop-portal-gtk networkmanager networkmanager-wifi networkmanager-cli wpa_supplicant
  snapshot grim"   # grim: screenshots for checking the UI from the PC
APPS="calls chatty gnome-contacts gnome-clocks gnome-calculator gnome-text-editor gnome-console loupe gnome-weather
  gnome-maps epiphany gnome-calendar showtime decibels gnome-sound-recorder portfolio"
PKGS=$(echo $BASE $PHONE $APPS "$@")
ssh $O $H "date -s @$(date +%s) > /dev/null"
# (a first version ran all of this in one `set -e` ssh command and died silently with ssh exit 255 before printing
# anything; step by step it works - 2026-11-05)
ssh $O $H "D=/dev/\$(for d in /sys/class/block/sd*; do grep -q '^PARTNAME=spare\$' \$d/uevent && echo \${d##*/}; done)
  [ \"\$D\" != /dev/ ] || { echo 'no spare partition'; exit 1; }
  mkdir -p $R; mountpoint -q $R || mount \$D $R || exit 1; df -h $R | tail -1
  wget -q -O /dev/null -T 8 https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64/APKINDEX.tar.gz || { echo 'no internet: join Wi-Fi first'; exit 1; }
  mkdir -p $R/etc/apk; cp -a /etc/apk/keys $R/etc/apk/
  printf 'https://dl-cdn.alpinelinux.org/alpine/v3.22/main\nhttps://dl-cdn.alpinelinux.org/alpine/v3.22/community\n' > $R/etc/apk/repositories
  [ -f $R/lib/apk/db/installed ] || apk --root $R --initdb --arch aarch64 add alpine-baselayout alpine-keys apk-tools | tail -1"
# the big install (~550 packages, ~10 min) runs under nohup on the phone so a dropped ssh cannot cut it off
ssh $O $H "nohup sh -c 'apk --root $R update && apk --root $R add --no-progress $PKGS; echo APK_RC=\$?' > /tmp/apk-install.log 2>&1 < /dev/null &"
until ssh $O $H 'grep -q APK_RC= /tmp/apk-install.log'; do sleep 20; done
ssh $O $H "tail -4 /tmp/apk-install.log; echo \"installed: \$(apk --root $R info 2>/dev/null | wc -l) packages\"; df -h $R | tail -1"
# our IMX351 libcamera build over the stock one (same 0.5.1 ABI)
[ -f artifacts/local/libcamera-imx351-overlay.tar.gz ] && cat artifacts/local/libcamera-imx351-overlay.tar.gz | ssh $O $H "tar -xzf - -C $R && echo 'libcamera-imx351 on top'"
# our (first-guess) soft-ISP tuning for the IMX351: AWB + a colour matrix (tools/linux/camera/imx351.yaml)
cat tools/linux/camera/imx351.yaml | ssh $O $H "cat > $R/usr/share/libcamera/ipa/simple/imx351.yaml && echo 'imx351.yaml tuning installed'"
echo ROOTFS_INSTALL_DONE
