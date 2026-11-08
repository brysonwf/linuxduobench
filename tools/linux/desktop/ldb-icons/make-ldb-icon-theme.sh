#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# The Linux Duo Bench icon series (black silhouette + one yellow light on a navy tile; the boot animation's penguin,
# made by the linuxduobench-art generator, credits in tools/linux/bootanim/CREDITS.md) as an icon THEME:
# "linuxduobench", inheriting breeze-dark (laptop/LXQt session) then Adwaita + hicolor, so only these names change.
# usage: make-ldb-icon-theme.sh <out-root>   -> <out-root>/usr/share/icons/linuxduobench/
set -e
S=$(cd "$(dirname "$0")" && pwd)/svg; R=$1/usr/share/icons/linuxduobench; A=$R/scalable/apps
rm -rf $R; mkdir -p $A
cat > $R/index.theme <<'EOF'
[Icon Theme]
Name=Linux Duo Bench
Comment=Surface Duo workbench icons: one yellow light on a navy tile
Inherits=breeze-dark,Adwaita,hicolor
Directories=scalable/apps

[scalable/apps]
Size=256
MinSize=16
MaxSize=512
Type=Scalable
Context=Applications
EOF
# icon -> the freedesktop / app names it stands for
map() { src=$1; shift; for n in "$@"; do tr -d '\r' < $S/$src.svg > $A/$n.svg; done; }
map logo      linuxduobench start-here start-here-lxqt distributor-logo
map terminal  utilities-terminal foot org.codeberg.dnkl.foot
map files     system-file-manager pcmanfm-qt dev.tchx84.Portfolio
map settings  preferences-system preferences-desktop lxqt-config org.gnome.Settings
map monitor   utilities-system-monitor qps lxqt-sysstat
map bluetooth preferences-system-bluetooth blueman
map sound     multimedia-volume-control pavucontrol-qt org.pulseaudio.pavucontrol
map keyboard  input-keyboard org.duo.Keyboard
map apps      applications-all view-app-grid waydroid
map wifi      preferences-system-network network-manager nm-connection-editor
map battery   preferences-system-power lxqt-powermanagement
for n in bench hinge pen span zoom; do map $n duo-$n; done
echo "linuxduobench: $(ls $A | wc -l) icons in $R"
