#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Build libcamera 0.7.2 WITH THE GPU SOFT ISP (DebayerEGL, -Dsoftisp-gpu=enabled) + our IMX351 patches
# (camera/libcamera-imx351.py), and PipeWire's libcamera SPA plugin against it, NATIVELY on the phone's postmarketOS
# (sda11, on disk in /var/tmp - not RAM). The phone's owner runs it (it builds fetched outside code):
#   `! sh tools/linux/camera/duo-libcamera-build-pmos.sh`
# Why the PipeWire plugin: 0.7 changes the soname (libcamera.so.0.5 -> .0.7); GNOME Snapshot reaches the camera through
# PipeWire's libspa-libcamera.so, which is linked to 0.5 - without a rebuild it would keep the old CPU-only path.
# PW_V must match the installed pipewire (apk info pipewire; 1.4.7 on pmOS v25.06).
# Out: artifacts/local/libcamera-0.7-gpu-overlay.tar.gz (DESTDIR tree: /usr/lib/libcamera.so.0.7*, IPA, cam, gst plugin,
#   /usr/lib/spa-0.2/libcamera/libspa-libcamera.so). Installing it is a separate, reversible step (Claude backs up first).
# LSC=1 (2026-11-07, Android parity: lens shading): libcamera MASTER, which already contains the "LSC for SoftISP
#   simple pipeline" series (merged 2026-10-22: src/ipa/softisp/algorithms/lsc.cpp; the v16 mbox no longer applies);
#   output libcamera-lsc-gpu-overlay.tar.gz. SERIES=<mbox> still applies a patch series with git am if ever needed.
#   Android's own shading meshes for it: camera/chromatix-lsc-extract.py --yaml <grid> (generated locally).
set -e
V=${V:-0.7.2}; PW_V=${PW_V:-1.4.7}; TAG=0.7; IPAS=simple   # master renamed the IPA: softisp
K=artifacts/local/duo; H=root@169.254.66.1
O="-i $K -o ConnectTimeout=5 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
mkdir -p artifacts/local
T=artifacts/local/libcamera-v$V.tar.gz; P=artifacts/local/pipewire-$PW_V.tar.gz; M=""
if [ "$LSC" = 1 ]; then
  V=master; TAG=lsc; IPAS=softisp; T=artifacts/local/libcamera-master.tar.gz; M=${SERIES:-}
  [ -s $T ] || curl -fL -o $T https://github.com/libcamera-org/libcamera/archive/refs/heads/master.tar.gz
fi
[ -s $T ] || curl -fL -o $T https://github.com/libcamera-org/libcamera/archive/refs/tags/v$V.tar.gz
[ -s $P ] || curl -fL -o $P https://gitlab.freedesktop.org/pipewire/pipewire/-/archive/$PW_V/pipewire-$PW_V.tar.gz ||
  curl -fL -o $P https://github.com/PipeWire/pipewire/archive/refs/tags/$PW_V.tar.gz
echo "sources: libcamera $(md5sum $T | cut -c1-8), pipewire $(md5sum $P | cut -c1-8)"
ssh $O $H "date -s @$(date +%s) > /dev/null; apk add -q build-base meson samurai pkgconf python3 py3-jinja2 py3-ply py3-yaml \
  yaml-dev eudev-dev gnutls-dev libevent-dev linux-headers glib-dev gstreamer-dev gst-plugins-base-dev libunwind-dev \
  openssl mesa-dev libdrm-dev dbus-dev git > /dev/null 2>&1; which meson ninja samu gcc | head -3"   # apk exits 1 on pmOS (mkinitfs trigger)
tr -d '\r' < "$(dirname "$0")/libcamera-imx351.py" | ssh $O $H 'cat > /var/tmp/libcamera-imx351.py'
tr -d '\r' < "$(dirname "$0")/pipewire-libcamera-framerate.py" | ssh $O $H 'cat > /var/tmp/pipewire-libcamera-framerate.py'
cat $T | ssh $O $H "cat > /var/tmp/libcamera-v$V.tar.gz"
cat $P | ssh $O $H "cat > /var/tmp/pipewire-$PW_V.tar.gz"
if [ -n "$M" ]; then cat $M | ssh $O $H 'cat > /var/tmp/libcamera-series.mbox'; else ssh $O $H 'rm -f /var/tmp/libcamera-series.mbox'; fi
ssh $O $H "set -e; cd /var/tmp; rm -rf lc07 lc07b lc07d pw pwb; mkdir lc07 pw
  tar -xzf libcamera-v$V.tar.gz -C lc07 --strip-components=1; tar -xzf pipewire-$PW_V.tar.gz -C pw --strip-components=1
  if [ -s /var/tmp/libcamera-series.mbox ]; then
    cd lc07; git init -q; git add -A; git -c user.name=duo -c user.email=duo@localhost commit -qm base
    git -c user.name=duo -c user.email=duo@localhost am -q /var/tmp/libcamera-series.mbox ||
      { git -c user.name=duo -c user.email=duo@localhost am --abort; echo 'LSC series does NOT apply on this master - report to Claude'; exit 1; }
    echo \"LSC series applied: \$(git log --oneline | head -7 | tail -6 | wc -l) patches\"; cd /var/tmp
  fi
  python3 -I /var/tmp/libcamera-imx351.py /var/tmp/lc07
  cd lc07
  # -Db_ndebug=true (2026-11-07): with asserts on, master's PipelineHandler::stop() ASSERT(queuedRequests_.empty())
  # aborted inside PipeWire whenever a camera stream stopped (closing Snapshot) -> PipeWire died = no audio
  meson setup /var/tmp/lc07b --prefix=/usr --buildtype=release -Db_ndebug=true -Dpipelines=simple -Dipas=$IPAS -Dsoftisp-gpu=enabled \
    -Dcam=enabled -Dqcam=disabled -Dgstreamer=enabled -Dv4l2=disabled -Dtracing=disabled -Ddocumentation=disabled \
    -Dpycamera=disabled -Dlc-compliance=disabled -Dtest=false -Dudev=enabled > /var/tmp/lc07-setup.log 2>&1 ||
    { tail -25 /var/tmp/lc07-setup.log; echo 'libcamera meson setup FAILED'; exit 1; }
  grep -iE 'GPU|SoftISP' /var/tmp/lc07-setup.log
  ninja -C /var/tmp/lc07b > /var/tmp/lc07-build.log 2>&1 || { tail -30 /var/tmp/lc07-build.log; echo 'libcamera build FAILED'; exit 1; }
  DESTDIR=/var/tmp/lc07d ninja -C /var/tmp/lc07b install > /dev/null
  echo 'libcamera $V built'
  # PipeWire's libcamera plugin against the new libcamera (found through the DESTDIR pkg-config file)
  sed -i 's|^prefix=.*|prefix=/var/tmp/lc07d/usr|' /var/tmp/lc07d/usr/lib/pkgconfig/libcamera*.pc
  cd /var/tmp/pw
  # PipeWire 1.4.7's plugin predates the libcamera 0.7 API: Camera model is a string_view, FrameBuffer::planes() a Span
  sed -i 's/return std::move(model.value());/return std::string(model.value());/' spa/plugins/libcamera/libcamera-device.cpp
  sed -i 's/const std::vector<libcamera::FrameBuffer::Plane> &planes = bufs\[0\]->planes();/const auto planes = bufs[0]->planes();/' spa/plugins/libcamera/libcamera-utils.cpp
  # libcamera master (0.8): properties::CameraLocation{Front,Back,External} -> Location{...}; headers need C++20 (below)
  grep -rq CameraLocationFront /var/tmp/lc07d/usr/include/libcamera/libcamera/property_ids.h ||
    sed -i 's/properties::CameraLocation\(Front\|Back\|External\)/properties::Location\1/g' spa/plugins/libcamera/*.cpp
  # frame-rate range in EnumFormat (2026-11-07: without it Snapshot never ran its resolution choice)
  python3 -I /var/tmp/pipewire-libcamera-framerate.py /var/tmp/pw
  PKG_CONFIG_PATH=/var/tmp/lc07d/usr/lib/pkgconfig meson setup /var/tmp/pwb --prefix=/usr --buildtype=release \
    --auto-features=disabled -Db_ndebug=true -Dcpp_std=c++20 -Dlibcamera=enabled -Dspa-plugins=enabled -Dsession-managers=[] -Dexamples=disabled \
    -Dtests=disabled -Dman=disabled -Ddocs=disabled > /var/tmp/pw-setup.log 2>&1 ||
    { tail -25 /var/tmp/pw-setup.log; echo 'pipewire meson setup FAILED'; exit 1; }
  ninja -C /var/tmp/pwb spa/plugins/libcamera/libspa-libcamera.so > /var/tmp/pw-build.log 2>&1 ||
    { tail -30 /var/tmp/pw-build.log; echo 'pipewire plugin build FAILED'; exit 1; }
  sed -i 's|^prefix=.*|prefix=/usr|' /var/tmp/lc07d/usr/lib/pkgconfig/libcamera*.pc
  mkdir -p /var/tmp/lc07d/usr/lib/spa-0.2/libcamera
  cp /var/tmp/pwb/spa/plugins/libcamera/libspa-libcamera.so /var/tmp/lc07d/usr/lib/spa-0.2/libcamera/
  cd /var/tmp/lc07d && tar -czf /var/tmp/libcamera-$TAG-gpu-overlay.tar.gz . && ls -la /var/tmp/libcamera-$TAG-gpu-overlay.tar.gz"
ssh $O $H "cat /var/tmp/libcamera-$TAG-gpu-overlay.tar.gz" > artifacts/local/libcamera-$TAG-gpu-overlay.tar.gz
ls -la artifacts/local/libcamera-$TAG-gpu-overlay.tar.gz
echo "done - tell Claude 'libcamera 0.7 built'"
