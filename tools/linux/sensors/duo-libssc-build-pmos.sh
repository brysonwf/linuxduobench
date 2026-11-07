#!/bin/sh
# Build libssc 0.2.2 (pmOS v25.06's version) + our light-open-hang fix (sensors/libssc-0.2.2-light-open-hang.py) on the
# phone and install ONLY the library over the packaged one (backup /var/tmp/libssc-0.2.2-backup.tar.gz; rollback =
# tar -xzf it -C /). Then the light + proximity sensors can go back into iio-sensor-proxy (81-duo-ssc.rules).
# Run from the PC (Git Bash), phone on pmOS with SSH. Building fetched outside code: Bryson runs it or OKs it.
# usage: sh tools/linux/sensors/duo-libssc-build-pmos.sh [phone-ip]
set -e
H=root@${1:-169.254.66.1}; K=/c/Users/bryso/Projects/surface-duo-windows/artifacts/local/duo
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
D=$(dirname "$0"); V=0.2.2
T=/c/Users/bryso/Projects/surface-duo-windows/artifacts/local/libssc-$V.tar.gz
[ -s $T ] || curl -fL -o $T https://codeberg.org/DylanVanAssche/libssc/archive/v$V.tar.gz
echo "source: $(md5sum $T | cut -c1-8)"
cat $T | ssh $O $H "cat > /var/tmp/libssc-$V.tar.gz"
tr -d '\r' < $D/libssc-0.2.2-light-open-hang.py | ssh $O $H 'cat > /var/tmp/libssc-light-fix.py'
ssh $O $H "set -e; apk add -q build-base meson samurai pkgconf glib-dev libqmi-dev protobuf-c-dev protobuf-c-compiler > /dev/null 2>&1 || true
  cd /var/tmp; rm -rf libssc-src libssc-build; mkdir libssc-src; tar -xzf libssc-$V.tar.gz -C libssc-src --strip-components=1
  python3 -I /var/tmp/libssc-light-fix.py /var/tmp/libssc-src
  cd libssc-src; meson setup /var/tmp/libssc-build --prefix=/usr --buildtype=release > /var/tmp/libssc-setup.log 2>&1 ||
    { tail -20 /var/tmp/libssc-setup.log; exit 1; }
  ninja -C /var/tmp/libssc-build > /var/tmp/libssc-build.log 2>&1 || { tail -25 /var/tmp/libssc-build.log; exit 1; }
  ls -la /var/tmp/libssc-build/src/libssc.so*
  cd /; [ -s /var/tmp/libssc-$V-backup.tar.gz ] || tar -czf /var/tmp/libssc-$V-backup.tar.gz usr/lib/libssc.so*
  real=\$(readlink -f /usr/lib/libssc.so.0); new=\$(ls /var/tmp/libssc-build/src/libssc.so.*.* | head -1)
  cp \$new \$real && echo \"installed \$new over \$real (backup /var/tmp/libssc-$V-backup.tar.gz)\""
echo "done - restart iio-sensor-proxy with light re-enabled to test (Claude does this)"
