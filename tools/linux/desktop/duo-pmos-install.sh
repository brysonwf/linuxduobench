#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Turn the Alpine 3.22 install on the spare partition (duo-rootfs-install.sh) into postmarketOS v25.06 (= Alpine 3.22
# + the pmOS repo) with its Phosh UI and the Qualcomm SoC userspace (2026-11-05, request: "if it will make this outcome
# better lets go for it" - pmOS ships the session glue: tinydm auto-login, elogind, sounds, auto-rotate, modem).
# Runs apk ON THE PHONE over Wi-Fi like duo-rootfs-install.sh; nothing is formatted, the boot is not changed.
# The pmOS signing key comes from the postmarketos-keys package on the official mirror and was checked against the
# v25.06 APKINDEX signature (openssl dgst -sha1 -verify ... "Verified OK"); a local copy: artifacts/local/pmos-keys/.
# Borrowed from the SM8150 pmOS port device-oneplus-guacamole: soc-qcom (msm-modem/rmtfs, pd-mapper, tqftpserv, bootmac).
# usage (Git Bash, repo root): sh tools/linux/desktop/duo-pmos-install.sh
K=artifacts/local/duo; H=root@169.254.66.1; R=/mnt/duoroot
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
# py3-cairo/py3-evdev: tap box, calibration, keyboard app, touchpad; gtk4-layer-shell + wlr-randr: keyboard app;
# iproute2: duo-modem's veth stand-in for ModemManager; gzdoom + freedoom: Doom (2026-11-06)
PKGS="postmarketos-ui-phosh soc-qcom iio-sensor-proxy hexagonrpcd libssc q6voiced py3-cairo py3-evdev gtk4-layer-shell wlr-randr iproute2 gzdoom freedoom labwc pcmanfm-qt lxqt-panel lxqt-themes lxqt-qtplugin breeze-icons gvfs udisks2 qt6-qtwayland layer-shell-qt foot doas py3-vosk-api vosk-model-small-en-us lswt wlrctl lxqt-powermanagement delfin py3-numpy libevent zam-plugins-ladspa"   # zam: the speaker tuning's limiter (pmos/pipewire)   # 2nd line: Duo desktop (laptop mode, tools/linux/desktop/duo-desktop)
cat artifacts/local/pmos-keys/build.postmarketos.org.rsa.pub | ssh $O $H "mountpoint -q $R || exit 1
  cat > $R/etc/apk/keys/build.postmarketos.org.rsa.pub
  grep -q postmarketos $R/etc/apk/repositories || sed -i '1i https://mirror.postmarketos.org/postmarketos/v25.06' $R/etc/apk/repositories
  cp $R/etc/resolv.conf /etc/resolv.conf 2>/dev/null
  nohup sh -c 'chroot $R apk update && chroot $R apk add --no-progress $PKGS; echo APK_RC=\$?' > /tmp/pmos-install.log 2>&1 < /dev/null &"
until ssh $O $H 'grep -q APK_RC= /tmp/pmos-install.log'; do sleep 20; done
ssh $O $H "grep -iE 'error|fail' /tmp/pmos-install.log | tail -5; tail -2 /tmp/pmos-install.log; df -h $R | tail -1"
