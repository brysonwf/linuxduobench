#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Build libssc 0.2.2 (pmOS v25.06's version) + our open_sync hang fix (all sensors) (sensors/libssc-0.2.2-open-sync-hang.py) on the
# phone and install ONLY the library over the packaged one (backup /var/tmp/libssc-0.2.2-backup.tar.gz; rollback =
# tar -xzf it -C /). Then the light + proximity sensors can go back into iio-sensor-proxy (81-duo-ssc.rules).
# Run from the PC (Git Bash), phone on pmOS with SSH. It builds fetched outside code: the phone's owner runs it.
# usage: sh tools/linux/sensors/duo-libssc-build-pmos.sh [phone-ip]
set -e
# run from the repo root; artifacts/local = the local-only folder (from a git worktree: the main checkout's)
AL=artifacts/local; [ -d $AL ] || AL="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)/../artifacts/local"
H=root@${1:-169.254.66.1}; K=${DUO_KEY:-$AL/duo}
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
D=$(dirname "$0"); V=0.2.2
T=$AL/libssc-$V.tar.gz
[ -s $T ] || curl -fL -o $T https://codeberg.org/DylanVanAssche/libssc/archive/v$V.tar.gz
echo "source: $(md5sum $T | cut -c1-8)"
cat $T | ssh $O $H "cat > /var/tmp/libssc-$V.tar.gz"
tr -d '\r' < $D/libssc-0.2.2-open-sync-hang.py | ssh $O $H 'cat > /var/tmp/libssc-light-fix.py'
ssh $O $H "set -e; apk add -q build-base meson samurai pkgconf glib-dev libqmi-dev protobuf-c-dev protobuf-c-compiler python3-dev > /dev/null 2>&1 || true
  cd /var/tmp; rm -rf libssc-src libssc-build; mkdir libssc-src; tar -xzf libssc-$V.tar.gz -C libssc-src --strip-components=1
  python3 -I /var/tmp/libssc-light-fix.py /var/tmp/libssc-src
  cd libssc-src; meson setup /var/tmp/libssc-build --prefix=/usr --buildtype=release > /var/tmp/libssc-setup.log 2>&1 ||
    { tail -20 /var/tmp/libssc-setup.log; exit 1; }
  ninja -C /var/tmp/libssc-build > /var/tmp/libssc-build.log 2>&1 || { tail -25 /var/tmp/libssc-build.log; exit 1; }
  ls -la /var/tmp/libssc-build/src/libssc.so*
  cd /; [ -s /var/tmp/libssc-$V-backup.tar.gz ] || tar -czf /var/tmp/libssc-$V-backup.tar.gz usr/lib/libssc.so*
  real=\$(readlink -f /usr/lib/libssc.so.0); new=\$(find /var/tmp/libssc-build/src -maxdepth 1 -type f -name 'libssc.so*' | head -1)
  # copy beside + rename over it (writing into a library a running iio-sensor-proxy has mapped can crash it)
  cp \$new \$real.new && mv -f \$real.new \$real && echo \"installed \$new over \$real (backup /var/tmp/libssc-$V-backup.tar.gz)\"
  # marker for duo-pmos-prepare.sh: light + proximity go into iio-sensor-proxy only while THIS library is installed
  # (an apk upgrade that brings back the unpatched one changes the md5 -> prepare falls back to accel + compass)
  mkdir -p /etc/duo; md5sum \$real | cut -d' ' -f1 > /etc/duo/libssc-patched.md5"
echo "done - rerun duo-pmos-prepare.sh (or set the udev rule) to give iio-sensor-proxy light + proximity"
