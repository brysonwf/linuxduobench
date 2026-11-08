#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Make the postmarketOS install on the spare partition bootable as a real system (2026-11-05; pmos-boot-plan.md).
# Runs from the PC against the RAM workbench (sda11 mounted at /mnt/duoroot by duo-phosh.sh disk mode or by hand).
# Idempotent. Does what pmbootstrap's install step would do for a port, plus our Duo glue:
#  - deviceinfo (tools/linux/pmos/deviceinfo), duo-hw OpenRC service (touch, panel, GPU firmware), /etc/phosh/phoc.ini
#  - the tinydm auto-login user: "user", uid 10000, the groups pmbootstrap gives it; NO password is set - instead the
#    Phosh lock screen is switched off by a gschema override (setting a phone PIN stays the owner's choice)
#  - root SSH key login with the workbench key (the PC watcher reaches it at 169.254.66.1 like the RAM system)
#  - audio (D5): ALSA UCM for the Duo card (ucm/: speaker + mics, verb HiFi) + a WirePlumber rule hiding the built-in
#    snd-aloop Loopback card, so PipeWire's defaults are the phone's speaker and microphones
#  - first boot without ModemManager (it may take the modem straight online = the QLink crash; low-power first is the
#    safe order) and without the swapfile service (no 2 GB file written on first boot)
# usage (Git Bash, repo root): sh tools/linux/pmos/duo-pmos-prepare.sh
# DUO_PMOS_ROOT=/ applies everything to a RUNNING pmOS (live test, no reboot); default = sda11 mounted from the workbench
K=artifacts/local/duo; H=root@169.254.66.1; R=${DUO_PMOS_ROOT:-/mnt/duoroot}; P=$(dirname "$0")   # files next to this script
# ServerAliveInterval: the RAM workbench resets the phone when its USB link receives nothing for 60 s (USB-alive
# watchdog); a long quiet remote step (chroot apk add) did exactly that on 2026-11-07 - keep-alives keep it fed
O="-i $K -o ConnectTimeout=5 -o ServerAliveInterval=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
ssh $O $H "mountpoint -q $R" || { echo "sda11 is not mounted at $R"; exit 1; }
# ath10k's firmware-5.bin (WCN3990 "IE" container from linux-firmware, redistributable) - ONLY this file: pmOS installs
# no linux-firmware-ath10k, and that package's generic board-2.bin must stay off the phone (it crashed WCSS). Without
# firmware-5.bin the WLAN part of the modem firmware hit a fatal error (wlan_process qmi_platform 0x1092) and a manual
# modem restart then wedged USB (2026-11-05). Local copy: artifacts/local/ath10k-wcn3990/ (from Alpine 3.22's package).
# our kernel modules that pmOS lacks (built for the running kernel; local copies in artifacts/local) -> /lib/duo,
# loaded by duo-hw: flash LED (flash-mods/), and artifacts/local/duo-mods/ = the default initramfs's lib/duo (camera,
# venus/media, sound, haptics, charger) + qcom-pon (power key) - refresh it with the getmods step in pmos-boot-plan.md
for k in artifacts/local/flash-mods/led-class-flash.ko artifacts/local/flash-mods/leds-qcom-flash.ko; do
  [ -s $k ] && cat $k | ssh $O $H "mkdir -p $R/lib/duo; cat > $R/lib/duo/${k##*/}" && echo "installed /lib/duo/${k##*/}"
done
# one file at a time with an md5 check: the old `tar -cf - | ssh tar -xf -` left 23 of 25 modules EMPTY on the phone
# when this script ran from PowerShell (2026-11-06: no sound card, charger, camera, power key on the next boot)
if [ -d artifacts/local/duo-mods ]; then
  for f in $(cd artifacts/local/duo-mods && find . -name '*.ko' | sed 's|^\./||'); do
    want=$(md5sum < artifacts/local/duo-mods/$f | cut -d' ' -f1)
    got=$(ssh $O $H "mkdir -p \$(dirname $R/lib/duo/$f); cat > $R/lib/duo/$f; md5sum < $R/lib/duo/$f" < artifacts/local/duo-mods/$f | cut -d' ' -f1)
    [ "$want" = "$got" ] || { echo "module copy FAILED: $f"; exit 1; }
  done && echo "installed /lib/duo (camera, venus, sound, haptics, charger, qcom-pon; md5-checked)"
fi
# per-kernel module sets (2026-11-07, the clean kernel): artifacts/local/duo-mods-<release>.tar.gz (kernel/pack-test-modules
# + the pmosmods step in kernel-clean.md) -> /lib/duo/<release>/; duo-hw/duo-charger load /lib/duo/$(uname -r) first
for t in artifacts/local/duo-mods-6.*.tar.gz; do
  [ -s "$t" ] || continue; v=${t##*/duo-mods-}; v=${v%.tar.gz}
  n=$(ssh $O $H "rm -rf $R/lib/duo/$v; mkdir -p $R/lib/duo/$v; tar -xzf - -C $R/lib/duo/$v; find $R/lib/duo/$v -name '*.ko' | wc -l" < $t)
  echo "installed /lib/duo/$v ($n modules)"
done
# Linux Duo Bench boot animation (tools/linux/bootanim; frames + player from build-bootanim.sh, art kept out of git) and
# the LDB icon theme (tools/linux/desktop/ldb-icons) for the laptop desktop
B=artifacts/local/bootanim/bootanim.cpio.gz
[ -s $B ] && ssh $O $H "cd $R && rm -rf usr/share/duo/bootanim && zcat | cpio -idmu --quiet && ls usr/share/duo/bootanim | wc -l" < $B | sed 's/^/installed boot animation frames: /'
T=$(mktemp -d); sh $P/../desktop/ldb-icons/make-ldb-icon-theme.sh $T > /dev/null &&
  (cd $T && tar --owner=0 --group=0 -cf - usr/share/icons/linuxduobench) | ssh $O $H "cd $R && tar -xf - && echo installed icon theme linuxduobench"; rm -rf $T
# guard (2026-11-07): an archive's "." entry once made / mode 0700 (no user login, Phosh failed) - fix it if it ever recurs
ssh $O $H "chmod 755 $R; chown root:root $R/usr $R/usr/share $R/usr/share/icons 2>/dev/null; true"
# our static devmem (the PS_HOLD reset: `devmem 0x0c264000 w 0` - reboot/PSCI hangs this phone): pmOS's busybox has
# no devmem applet (2026-11-06); local copy artifacts/local/duo-bin/devmem (from the default initramfs)
[ -s artifacts/local/duo-bin/devmem ] && cat artifacts/local/duo-bin/devmem | ssh $O $H "mkdir -p $R/usr/local/sbin; cat > $R/usr/local/sbin/devmem; chmod 755 $R/usr/local/sbin/devmem" && echo "installed /usr/local/sbin/devmem"
A=artifacts/local/ath10k-wcn3990/firmware-5.bin.zst
[ -s $A ] && cat $A | ssh $O $H "mkdir -p $R/lib/firmware/ath10k/WCN3990/hw1.0; cat > $R/lib/firmware/ath10k/WCN3990/hw1.0/firmware-5.bin.zst" && echo "installed ath10k firmware-5.bin.zst"
for f in deviceinfo:usr/share/deviceinfo/deviceinfo duo-hw.initd:etc/init.d/duo-hw duo-modem.initd:etc/init.d/duo-modem \
         duo-watchdog.initd:etc/init.d/duo-watchdog duo-wdt-feeder:usr/local/sbin/duo-wdt-feeder phoc.ini:etc/phosh/phoc.ini \
         duo-sensors.initd:etc/init.d/duo-sensors duo-charger.initd:etc/init.d/duo-charger \
         duo-bootanim.initd:etc/init.d/duo-bootanim duo-bootanim-done.initd:etc/init.d/duo-bootanim-done \
         ../duo-charger-guard.sh:usr/local/sbin/duo-charger-guard.sh \
         ucm/conf.d/sdm845/MicrosoftCorporation-SurfaceDuo-1930.conf:usr/share/alsa/ucm2/conf.d/sdm845/MicrosoftCorporation-SurfaceDuo-1930.conf \
         ucm/Microsoft/SurfaceDuo/HiFi.conf:usr/share/alsa/ucm2/Microsoft/SurfaceDuo/HiFi.conf \
         ucm/Microsoft/SurfaceDuo/Speaker.conf:usr/share/alsa/ucm2/Microsoft/SurfaceDuo/Speaker.conf \
         wireplumber/51-duo-no-loopback.conf:etc/wireplumber/wireplumber.conf.d/51-duo-no-loopback.conf \
         pipewire/60-duo-speaker-tuning.conf:etc/pipewire/pipewire.conf.d/60-duo-speaker-tuning.conf \
         ../audio-tuning/duo-speaker-tuning.sh:usr/local/sbin/duo-speaker-tuning \
         ../audio-tuning/acdb-dump.py:usr/local/share/duo/audio-tuning/acdb-dump.py \
         ../audio-tuning/acdb-cal.py:usr/local/share/duo/audio-tuning/acdb-cal.py \
         ../audio-tuning/acdb-topologies.py:usr/local/share/duo/audio-tuning/acdb-topologies.py \
         nftables/02_duo_trusted_only.nft:etc/nftables.d/02_duo_trusted_only.nft \
         duo-health.sh:usr/local/sbin/duo-health \
         78-duo-mm-qcom-soc.rules:etc/udev/rules.d/78-duo-mm-qcom-soc.rules \
         80-duo-udisks-hide-ufs.rules:etc/udev/rules.d/80-duo-udisks-hide-ufs.rules \
         duo-mtp.initd:etc/init.d/duo-mtp \
         duo-bt-addr.initd:etc/init.d/duo-bt-addr duo-bt-addr.sh:usr/local/sbin/duo-bt-addr.sh \
         duo-gps-assist.initd:etc/init.d/duo-gps-assist duo-gps-assist.sh:usr/local/sbin/duo-gps-assist.sh \
         ../desktop/duo-mtp.sh:usr/local/sbin/duo-mtp.sh \
         ../desktop/duo-tapbox.py:usr/local/bin/duo-tapbox.py \
         ../desktop/duo-touch-calib.py:usr/local/sbin/duo-touch-calib.py \
         ../desktop/duo-move-window.py:usr/local/bin/duo-move-window \
         81-duo-edge-touch.rules:etc/udev/rules.d/81-duo-edge-touch.rules \
         50-duo-sensor-claim.rules:etc/polkit-1/rules.d/50-duo-sensor-claim.rules \
         ../desktop/duo-edge.py:usr/local/bin/duo-edge.py ../desktop/org.duo.Edge.desktop:etc/xdg/autostart/org.duo.Edge.desktop \
         ../camera/duo-autofocus.py:usr/local/bin/duo-autofocus.py ../camera/org.duo.Autofocus.desktop:etc/xdg/autostart/org.duo.Autofocus.desktop; do
# duo-edge.py (2026-11-06): hinge-band touch correction + outer-edge swipe moves the app to the other screen (Phosh)
# (the hinge tabs, duo-screen-tab, were dropped 2026-11-06; the script stays in the repo)
  src=${f%%:*}; dst=${f#*:}
  [ -s $P/$src ] || { echo "missing $P/$src"; exit 1; }
  tr -d '\r' < $P/$src | ssh $O $H "mkdir -p \$(dirname $R/$dst); cat > $R/$dst" && echo "installed /$dst"
done
# Hingeboard = the keyboard / laptop-mode app (own repo since 2026-11-07: github.com/brysonwf/hingeboard), installed
# from a local checkout (HINGEBOARD=<dir>, default ../hingeboard next to this repo) with its install.sh. The old duo-*
# names it replaces are removed; a tinydm default still on the old desktop session moves to Hingeboard's.
HB=${HINGEBOARD:-../hingeboard}
if [ -f "$HB/install.sh" ]; then
  ssh $O $H "cd $R && rm -f usr/local/bin/duo-keyboard usr/local/bin/duo-keyboard.py usr/local/bin/duo-touchpad.py \
    usr/local/bin/duo-display-mode usr/local/bin/duo-dictate.py usr/local/bin/duo-dock-watch usr/local/bin/duo-desktop-session \
    usr/local/sbin/duo-session usr/local/share/applications/org.duo.Keyboard.desktop etc/xdg/autostart/org.duo.DockWatch.desktop \
    etc/udev/rules.d/79-duo-uinput.rules usr/share/wayland-sessions/duo-desktop.desktop etc/doas.d/duo-session.conf etc/xdg/labwc/autostart etc/xdg/labwc/environment etc/xdg/labwc/rc.xml"
  (cd "$HB" && tar cf - --exclude=.git .) | ssh $O $H "rm -rf /tmp/hingeboard; mkdir -p /tmp/hingeboard; tar xf - -C /tmp/hingeboard; ROOT=$R sh /tmp/hingeboard/install.sh"
  # its packages: wl-mirror (TV mirror), Vosk + the small English model (the keyboard's offline voice-to-text button)
  ssh $O $H "chroot $R sh -c 'apk info -e wl-mirror py3-vosk-api vosk-model-small-en-us > /dev/null || apk add -q wl-mirror py3-vosk-api vosk-model-small-en-us' < /dev/null 2>&1 | tail -1"
  ssh $O $H "L=\$(readlink $R/var/lib/tinydm/default-session.desktop 2>/dev/null); case \"\$L\" in *duo-desktop*) ln -sf /usr/share/wayland-sessions/hingeboard-desktop.desktop $R/var/lib/tinydm/default-session.desktop; echo 'tinydm: desktop session -> Hingeboard';; esac"
else
  echo "WARNING: no Hingeboard checkout at $HB - the keyboard app is not installed"
fi
# reachable while DOCKED (the dock takes the USB-C port, so no USB network): hostname "duo" + avahi = ssh root@duo.local
# over Wi-Fi (the firewall accepts inbound on wlan)
ssh $O $H "chroot $R sh -c 'command -v avahi-daemon > /dev/null || apk add -q avahi' < /dev/null 2>&1 | tail -1; echo duo > $R/etc/hostname; grep -q '^127.0.1.1' $R/etc/hosts || printf '127.0.1.1\tduo\n' >> $R/etc/hosts; chroot $R rc-update add avahi-daemon default > /dev/null 2>&1"
# duo-gps (tools/linux/modem/duo-gps.c, built ON pmOS: gcc duo-gps.c $(pkg-config --cflags --libs qmi-glib)) for
# duo-gps-assist; local copy artifacts/local/duo-gps-pmos (prepare may run from the workbench, which has no compiler)
[ -s artifacts/local/duo-gps-pmos ] && cat artifacts/local/duo-gps-pmos | ssh $O $H "mkdir -p $R/usr/local/bin; cat > $R/usr/local/bin/duo-gps; chmod 755 $R/usr/local/bin/duo-gps" && echo "installed /usr/local/bin/duo-gps"
# our IMX351 libcamera build, WHOLE overlay (local only: artifacts/local/libcamera-imx351-overlay.tar.gz from
# camera/duo-libcamera-build.sh). 2026-11-06: only libcamera.so had been copied to pmOS - ipa_soft_simple.so (soft AE/AWB)
# was missing, so the sensor sat at max exposure + gain with no white balance (dark cyan picture). Verified by md5.
L=artifacts/local/libcamera-imx351-overlay.tar.gz
# PREFERRED since 2026-11-07: libcamera 0.7.2 with the GPU soft ISP (camera/duo-libcamera-build-pmos.sh; Adreno 640 via
# Mesa freedreno; 1080p up to 228 fps = the sensor limit, ~40 % less CPU at 30 fps) + PipeWire's plugin rebuilt for it
G=artifacts/local/libcamera-0.7-gpu-overlay.tar.gz
if [ -s $G ]; then
  cat $G | ssh $O $H "tar -xzf - -C $R && chroot $R apk add -q patchelf > /dev/null 2>&1;
    for f in $R/usr/lib/spa-0.2/libcamera/libspa-libcamera.so $R/usr/lib/libcamera.so.0.7.* $R/usr/lib/gstreamer-1.0/libgstlibcamera.so $R/usr/bin/cam $R/usr/lib/libcamera/ipa/*.so; do
      [ -f \$f ] && [ ! -L \$f ] && patchelf --remove-rpath \$f 2>/dev/null; done; true" &&
    echo "libcamera 0.7 GPU overlay installed"
  tr -d '\r' < $P/../camera/imx351-0.7.yaml | ssh $O $H "cat > $R/usr/share/libcamera/ipa/simple/imx351.yaml" && echo "imx351.yaml (0.7) installed"
elif [ -s $L ]; then
  cat $L | ssh $O $H "tar -xzf - -C $R" && W=$(tar -xzOf $L ./usr/lib/libcamera/ipa/ipa_soft_simple.so | md5sum | cut -c1-32) &&
    ssh $O $H "md5sum $R/usr/lib/libcamera/ipa/ipa_soft_simple.so" | grep -q $W && echo "libcamera-imx351 overlay installed (soft IPA md5 ok)" ||
    { echo "libcamera overlay: soft IPA md5 MISMATCH"; exit 1; }
  tr -d '\r' < $P/../camera/imx351.yaml | ssh $O $H "cat > $R/usr/share/libcamera/ipa/simple/imx351.yaml" && echo "imx351.yaml tuning installed"
else echo "no $L: camera keeps the stock libcamera (no IMX351 helper)"; fi
# (sent on stdin, not as the ssh command: the block is ~12 KB and the workbench's dropbear drops a command longer than
# its MAX_CMD_LEN (9000) - "Connection reset by peer", the rest of the setup silently skipped; 2026-11-07)
CMD="R=$R
  chmod 755 \$R/etc/init.d/duo-hw \$R/etc/init.d/duo-modem; cp \$R/usr/share/deviceinfo/deviceinfo \$R/usr/share/deviceinfo/device-microsoft-duo
  chroot \$R rc-update add duo-hw default > /dev/null; chroot \$R rc-update add duo-modem default > /dev/null
  chmod 755 \$R/etc/init.d/duo-mtp \$R/usr/local/sbin/duo-mtp.sh; chroot \$R rc-update add duo-mtp default > /dev/null
  chmod 755 \$R/etc/init.d/duo-bt-addr \$R/usr/local/sbin/duo-bt-addr.sh; chroot \$R rc-update add duo-bt-addr default > /dev/null
  chmod 755 \$R/etc/init.d/duo-gps-assist \$R/usr/local/sbin/duo-gps-assist.sh; chroot \$R rc-update add duo-gps-assist default > /dev/null
  # CLOCK (2026-11-07): pmOS swclock-offset reads /sys/class/rtc/rtc0 = rtc-efi, which fails on the Duo (I/O error) ->
  # every boot started in 1970 until chronyd synced (HTTPS failed meanwhile: Web 'Problem Loading Page'). Point both
  # scripts at the PMIC RTC (rtc-pm8xxx, keeps counting across resets). A pmOS package update reverts this: rerun.
  for f in \$R/usr/bin/swclock-offset-boot \$R/usr/bin/swclock-offset-shutdown; do
    grep -q rtc-pm8xxx \$f || sed -i 's|^rtc_sys_node=\"/sys/class/rtc/rtc0/since_epoch\"|rtc_sys_node=\$(for r in /sys/class/rtc/rtc*; do grep -q pm8xxx \$r/name \&\& echo \$r/since_epoch; done \| head -1)  # Duo: PMIC RTC|' \$f
  done
  chmod 755 \$R/etc/init.d/duo-sensors; chroot \$R rc-update add duo-sensors default > /dev/null
  chmod 755 \$R/etc/init.d/duo-charger \$R/usr/local/sbin/duo-charger-guard.sh; chroot \$R rc-update add duo-charger default > /dev/null
  # Microsoft's sw-JEITA + step charge profile (android-parity.md item 3; enabled 2026-11-07)
  mkdir -p \$R/etc/duo; [ -f \$R/etc/duo/charge-profile ] || echo android > \$R/etc/duo/charge-profile
  chmod 755 \$R/usr/local/bin/duo-tapbox.py \$R/usr/local/sbin/duo-touch-calib.py \$R/usr/local/bin/duo-move-window \$R/usr/local/bin/duo-edge.py \$R/usr/local/bin/duo-autofocus.py \$R/usr/local/sbin/duo-health \$R/usr/local/sbin/duo-speaker-tuning
  # watchdog takeover from the initramfs bridge feeder (boot runlevel = early, before sshd/tinydm)
  chmod 755 \$R/etc/init.d/duo-watchdog \$R/usr/local/sbin/duo-wdt-feeder; chroot \$R rc-update add duo-watchdog boot > /dev/null
  # Linux Duo Bench boot animation: plays from the boot runlevel, ended before tinydm (Phosh needs the panels)
  chmod 755 \$R/etc/init.d/duo-bootanim \$R/etc/init.d/duo-bootanim-done
  chroot \$R rc-update add duo-bootanim boot > /dev/null; chroot \$R rc-update add duo-bootanim-done default > /dev/null
  # no 'An upgrade is available!' page at every login (2026-11-06; v25.12 exists, we stay on v25.06 = Alpine 3.22)
  mkdir -p \$R/home/user/.config/autostart
  printf '[Desktop Entry]\nType=Application\nName=postmarketOS upgrade notification\nHidden=true\n' > \$R/home/user/.config/autostart/org.postmarketos.Upgrade.desktop
  chroot \$R chown -R user:user /home/user/.config
  # qmicli for duo-modem's low-power step (needs the phone online, e.g. Wi-Fi in the RAM workbench)
  chroot \$R sh -c 'command -v qmicli > /dev/null || apk add -q qmi-utils' 2>&1 | tail -1
  # iproute2: duo-modem makes the veth stand-in net port for ModemManager (busybox ip cannot add links); modemmanager
  # stays OUT of the runlevel - duo-modem starts it once the modem is in low-power
  chroot \$R sh -c '/sbin/ip -V 2>&1 | grep -q iproute2 || apk add -q iproute2' 2>&1 | tail -1
  for s in modemmanager swapfile; do chroot \$R rc-update del \$s default > /dev/null 2>&1 && echo \"off for the first boot: \$s\"; done
  # userspace pd-mapper off: our kernel has CONFIG_QCOM_PD_MAPPER=y and pmOS's daemon segfaults next to it (2026-11-06)
  chroot \$R rc-update del pd-mapper boot > /dev/null 2>&1 && echo 'off: pd-mapper (in-kernel PD mapper)'
  # auto-login user like pmbootstrap: uid 10000, groups for audio/video/input/network/feedback
  grep -q '^user:' \$R/etc/passwd || chroot \$R adduser -D -u 10000 -s /bin/sh -g 'Duo user' user
  for g in audio input netdev plugdev video wheel feedbackd seat; do chroot \$R addgroup user \$g 2>/dev/null; done
  # EMPTY password (not locked): Phosh still shows its lock screen at session start, and a locked account ('!') could
  # never unlock it; base-auth has pam_unix nullok, so an empty passcode unlocks (request: \"i don't have a passcode\")
  chroot \$R passwd -d user > /dev/null
  echo \"user: \$(chroot \$R id user)\"
  # no lock screen (no password set on purpose)
  # idle-delay 0: the Duo's power button is not an input device yet, so a blanked screen could not be woken (2026-11-05)
  # orientation-lock OFF (2026-11-06, request: \"i only want orientation locked on the keyboard app, other auto should
  # work\"): duo-edge.py rotates touch with the outputs and makes DSI-2 follow DSI-1; the keyboard's labwc session
  # never rotates. phoc scale-to-fit (2026-11-06 app sweep): Calculator's minimum height is taller than a 600 px
  # portrait screen (bottom row cut off). Since 2026-11-07 PER APP, not global (request: the camera icons are really
  # tiny / fix the scale so it's not an auto apply): global scale-to-fit shrank Snapshot to ~70 %. See 51-duo-phoc-scale.
  printf '[org.gnome.desktop.screensaver]\nlock-enabled=false\n\n[org.gnome.desktop.session]\nidle-delay=uint32 0\n\n[org.gnome.desktop.a11y.applications]\nscreen-keyboard-enabled=true\n\n[org.gnome.settings-daemon.peripherals.touchscreen]\norientation-lock=false\n\n[sm.puri.phoc]\nscale-to-fit=false\n' > \$R/usr/share/glib-2.0/schemas/99-duo.gschema.override
  # TWO-SCREEN TOUCH (2026-11-06): phoc maps each touchscreen to an output by gsettings
  # org.gnome.desktop.peripherals.touchscreen (path .../touchscreens/VID:PID/, key output = [make, model, serial]).
  # Works since our drivers make both sides distinct: spi-hid-duo gives the left screen 045E:0C02, the panel driver an
  # EDID (LG Display / Surface Duo / DSI host). System-wide default via a dconf 'local' db (user keys still override).
  mkdir -p \$R/etc/dconf/profile \$R/etc/dconf/db/local.d
  printf 'user-db:user\nsystem-db:local\n' > \$R/etc/dconf/profile/user
  printf \"[org/gnome/desktop/peripherals/touchscreens/045e:0c02]\noutput=['LG Display', 'Surface Duo', 'ae94000.dsi']\n\n[org/gnome/desktop/peripherals/touchscreens/045e:0c01]\noutput=['LG Display', 'Surface Duo', 'ae96000.dsi']\n\" > \$R/etc/dconf/db/local.d/50-duo-touch
  # phoc scale-to-fit per app (path = the munged app id: lower case, non-alnum -> '-'); add an app here when it doesn't fit
  printf '[sm/puri/phoc/application/org-gnome-calculator]\nscale-to-fit=true\n' > \$R/etc/dconf/db/local.d/51-duo-phoc-scale
  chroot \$R dconf update && echo 'dconf: touchscreen -> output mapping (left 0C02 = DSI-1, right 0C01 = DSI-2)'
  # iio-sensor-proxy (libssc build) finds the SLPI sensors through this tag on the FastRPC device (D4, 2026-11-06)
  mkdir -p \$R/etc/udev/rules.d
  # light + proximity only with OUR libssc (sensors/duo-libssc-build-pmos.sh: stock 0.2.2's open_sync waits for a first
  # report that on-change sensors never send -> the proxy's main loop froze, 2026-11-07); marker = that library's md5
  SSC='ssc-accel ssc-compass'
  [ -s \$R/etc/duo/libssc-patched.md5 ] && [ \"\$(md5sum \$R/usr/lib/libssc.so.0 | cut -d' ' -f1)\" = \"\$(cat \$R/etc/duo/libssc-patched.md5)\" ] &&
    SSC='ssc-accel ssc-light ssc-proximity ssc-compass'
  echo \"iio-sensor-proxy sensors: \$SSC\"
  printf '# Surface Duo: SLPI sensors via hexagonrpcd + libssc for iio-sensor-proxy (duo-sensors service)\nSUBSYSTEM==\"misc\", KERNEL==\"fastrpc-*\", ENV{IIO_SENSOR_PROXY_TYPE}=\"'\"\$SSC\"'\", ENV{ACCEL_MOUNT_MATRIX}=\"-1, 0, 0; 0, -1, 0; 0, 0, 1\"\n' > \$R/etc/udev/rules.d/81-duo-ssc.rules
  # ACCEL_MOUNT_MATRIX (2026-11-06): upright read 'bottom-up' (Phosh turned both screens upside down) -> X and Y negated.
  # It must sit on fastrpc-* : iio-sensor-proxy opens the accelerometer through fastrpc-ADSP (its -v log: \"Found SSC
  # accelerometer at .../fastrpc-adsp\"); on fastrpc-sdsp only it fell back to identity. Verified upright = 'normal'.
  chroot \$R glib-compile-schemas /usr/share/glib-2.0/schemas && echo 'gschema override compiled'
  # Phosh starts UNLOCKED (phosh -U): its session-start lock screen ignores lock-enabled=false and would not take an
  # empty passcode (2026-11-05). gnome-session starts the shell from mobi.phosh.Shell.desktop; /usr/local/share wins.
  mkdir -p \$R/usr/local/share/applications
  sed 's|^Exec=\\([^ ]*libexec/phosh\\)\\(.*\\)|Exec=\\1 -U\\2|' \$R/usr/share/applications/mobi.phosh.Shell.desktop > \$R/usr/local/share/applications/mobi.phosh.Shell.desktop
  echo \"phosh: \$(grep ^Exec \$R/usr/local/share/applications/mobi.phosh.Shell.desktop)\"
  # WebKitGTK (GNOME Web, Calendar): its DMA-BUF renderer ate ~4 GB of GPU memory in 4 s on ANY page (plain text
  # included) with CCU GPU faults; the OOM killer then shot phosh (RSS-based) = the whole session restarted, and the
  # killed PipeWire left DSP streams open (q6asm EALREADY bursts). WEBKIT_DISABLE_DMABUF_RENDERER=1: 0 faults, no OOM,
  # renders (A/B 2026-11-06, workbench/pmos-boot-plan.md). tinydm sources /etc/profile -> profile.d for the session.
  printf '# Surface Duo: WebKitGTK DMA-BUF renderer runs away with GPU memory on freedreno a640 (pmos-boot-plan.md)\nexport WEBKIT_DISABLE_DMABUF_RENDERER=1\n' > \$R/etc/profile.d/60-duo-webkit.sh
  # Calculator: its entry takes focus at start -> squeekboard pops up over the keypad (2026-11-06). GTK4's simple
  # IM context skips Wayland text-input (no OSK) but still takes hardware/uinput keys; A/B verified (OSK Visible true/false).
  [ -f \$R/usr/share/applications/org.gnome.Calculator.desktop ] && sed 's|^Exec=gnome-calculator|Exec=env GTK_IM_MODULE=gtk-im-context-simple gnome-calculator|' \$R/usr/share/applications/org.gnome.Calculator.desktop > \$R/usr/local/share/applications/org.gnome.Calculator.desktop && echo \"calculator: \$(grep ^Exec= \$R/usr/local/share/applications/org.gnome.Calculator.desktop | head -1)\"
  # root SSH key = the workbench key
  mkdir -p \$R/root/.ssh; chmod 700 \$R/root/.ssh; cp /root/.ssh/authorized_keys \$R/root/.ssh/authorized_keys
  chmod 600 \$R/root/.ssh/authorized_keys; echo \"root keys: \$(wc -l < \$R/root/.ssh/authorized_keys)\"
  grep -q '^PermitRootLogin' \$R/etc/ssh/sshd_config.d/60-duo.conf 2>/dev/null || printf 'PermitRootLogin prohibit-password\n' > \$R/etc/ssh/sshd_config.d/60-duo.conf
  # USB LINK (3rd pmOS boot, 2026-11-06): pmOS's /usr/lib/NetworkManager/conf.d/50-tethering.conf makes NM manage
  # usb0 (keep-configuration=no) with its 172.16.42.1 profile -> our 169.254.66.1 / 10.66.0.1 vanished, the PC lost
  # SSH ~40 s into boot and the USB-alive watchdog reset the phone. Same section in /etc wins: usb0 unmanaged.
  mkdir -p \$R/etc/NetworkManager/conf.d
  printf '[main]\nplugins=keyfile\n\n[keyfile]\nunmanaged-devices=except:interface-name:wlan0\n\n[device-usb0]\nmatch-device=interface-name:usb0\nmanaged=false\n' > \$R/etc/NetworkManager/conf.d/50-duo.conf
  # WirePlumber system-wide (the session user is 'user', not root): offer only the libcamera camera, not the raw
  # CAMSS/Venus V4L2 nodes (Snapshot saw 'Qualcomm Camera Subsystem [v4l2]' and no camera, 2026-11-06)
  mkdir -p \$R/etc/wireplumber/wireplumber.conf.d
  printf 'wireplumber.profiles = {\n  main = {\n    monitor.v4l2 = disabled\n  }\n}\n' > \$R/etc/wireplumber/wireplumber.conf.d/50-duo-no-v4l2.conf
  # USB serial console fallback: a root shell on the gadget's ACM port (ttyGS0 = COM4 on the PC), like the RAM
  # workbench - reachable only over the cable. Added after the second pmOS boot (2026-11-05): SSH timed out while USB
  # stayed enumerated (COM4 present) and the phone did not reset, with no way in to see why. (Not the firewall:
  # pmOS's postmarketos-config-nftables already accepts SSH and everything on usb*.)
  grep -q ttyGS0 \$R/etc/inittab || echo 'ttyGS0::respawn:/sbin/getty -n -l /bin/sh -L 115200 ttyGS0 vt100' >> \$R/etc/inittab
  echo \"default runlevel: \$(ls \$R/etc/runlevels/default | tr '\n' ' ')\""
printf '%s\n' "$CMD" | ssh $O $H sh
