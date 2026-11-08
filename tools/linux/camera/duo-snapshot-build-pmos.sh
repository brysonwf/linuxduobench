#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Build GNOME Snapshot 48.0.1 with camera/snapshot-preferred-ratio.py NATIVELY on the phone's postmarketOS (in
# /var/tmp, on disk) and install it behind a wrapper that sets SNAPSHOT_PREFERRED_RATIO=4:3 (2026-11-07: the preview
# filled only a 16:9 band of the 3:4 screen). It builds outside code: run it only with the owner's OK.
# usage (Git Bash, repo root): sh tools/linux/camera/duo-snapshot-build-pmos.sh   [H=root@<phone>]
# Rollback on the phone: mv /usr/libexec/snapshot.duo-orig /usr/bin/snapshot
set -e
V=48.0.1; K=artifacts/local/duo; H=${H:-root@169.254.66.1}
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
T=artifacts/local/snapshot-$V.tar.gz
[ -s $T ] || curl -fL -o $T https://gitlab.gnome.org/GNOME/snapshot/-/archive/$V/snapshot-$V.tar.gz
echo "source: $(md5sum $T | cut -c1-8)"
cat $T | ssh $O $H "cat > /var/tmp/snapshot-$V.tar.gz"
tr -d '\r' < "$(dirname "$0")/snapshot-preferred-ratio.py" | ssh $O $H 'cat > /var/tmp/snapshot-preferred-ratio.py'
ssh $O $H "date -s @$(date +%s) > /dev/null; apk add -q cargo rust meson samurai pkgconf glib-dev gtk4.0-dev libadwaita-dev \
  gstreamer-dev gst-plugins-base-dev gst-plugins-bad-dev desktop-file-utils gettext-dev appstream-glib \
  libseccomp-dev lcms2-dev > /dev/null 2>&1; \
  which cargo meson | head -2"   # apk exits 1 on pmOS (mkinitfs trigger) - check the tools instead
ssh $O $H "set -e; cd /var/tmp; rm -rf snapshot-$V sb; tar -xzf snapshot-$V.tar.gz; python3 -I snapshot-preferred-ratio.py snapshot-$V
  cd snapshot-$V; meson setup /var/tmp/sb --prefix=/usr --buildtype=release > /var/tmp/snapshot-setup.log 2>&1 ||
    { tail -20 /var/tmp/snapshot-setup.log; echo 'snapshot meson setup FAILED'; exit 1; }
  ninja -C /var/tmp/sb > /var/tmp/snapshot-build.log 2>&1 || { tail -30 /var/tmp/snapshot-build.log; echo 'snapshot build FAILED'; exit 1; }
  B=\$(find /var/tmp/sb -name snapshot -type f -perm -u+x | head -1); ls -la \$B
  [ -f /usr/libexec/snapshot.duo-orig ] || cp /usr/bin/snapshot /usr/libexec/snapshot.duo-orig
  install -m 755 \$B /usr/libexec/snapshot.duo
  # write the wrapper beside and MOVE it over (writing into /usr/bin/snapshot while Snapshot runs = ETXTBSY, 2026-11-07)
  printf '#!/bin/sh\n# Surface Duo: Snapshot with the 4:3 preferred ratio + tight rows (tools/linux/camera/snapshot-preferred-ratio.py)\nexport SNAPSHOT_PREFERRED_RATIO=\${SNAPSHOT_PREFERRED_RATIO:-4:3}\nexport SNAPSHOT_WIDTH_ALIGN=\${SNAPSHOT_WIDTH_ALIGN:-64}\nexport SNAPSHOT_VIEWFINDER_COVER=\${SNAPSHOT_VIEWFINDER_COVER:-1}\n# GTK Vulkan (turnip) hung the GPU right after a photo (2026-11-07) - GL renderer\nexport GSK_RENDERER=\${GSK_RENDERER:-ngl}\nexec /usr/libexec/snapshot.duo \"\$@\"\n' > /usr/bin/.snapshot.wrap
  chmod 755 /usr/bin/.snapshot.wrap; mv -f /usr/bin/.snapshot.wrap /usr/bin/snapshot; head -c 2 /usr/bin/snapshot | grep -q '#!' || { echo 'wrapper NOT installed'; exit 1; }
  cat /usr/bin/snapshot; echo SNAPSHOT_BUILD_DONE"
