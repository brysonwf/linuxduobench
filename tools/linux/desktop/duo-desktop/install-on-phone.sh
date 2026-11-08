#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Install the Duo desktop session ON THE PHONE (root, pmOS on sda11). Files are staged in /tmp/duo-desktop/ by the
# PC side (duo-pmos-prepare.sh or by hand). Idempotent.
set -e
S=/tmp/duo-desktop
U=user; H=/home/$U
mkdir -p /etc/xdg/labwc
for f in rc.xml autostart environment; do tr -d '\r' < $S/labwc/$f > /etc/xdg/labwc/$f; done
tr -d '\r' < $S/duo-desktop.desktop > /usr/share/wayland-sessions/duo-desktop.desktop
tr -d '\r' < $S/duo-desktop-session > /usr/local/bin/duo-desktop-session; chmod 755 /usr/local/bin/duo-desktop-session
tr -d '\r' < $S/duo-session > /usr/local/sbin/duo-session; chmod 755 /usr/local/sbin/duo-session
mkdir -p /etc/doas.d; tr -d '\r' < $S/duo-session-doas.conf > /etc/doas.d/duo-session.conf; chmod 644 /etc/doas.d/duo-session.conf
# desktop: Downloads (the folder the PC share exports) as an icon, plus Home / Trash / Computer (drives) / Network
mkdir -p $H/Desktop $H/Downloads
ln -sfn $H/Downloads $H/Desktop/Downloads
mkdir -p $H/.config/pcmanfm-qt/lxqt
C=$H/.config/pcmanfm-qt/lxqt/settings.conf
if ! grep -q '^DesktopShortcuts' $C 2>/dev/null; then
  printf '[Desktop]\nDesktopShortcuts=Home, Trash, Computer, Network\nWallpaperMode=stretch\nBgColor=#1f4f3a\n' >> $C
fi
# LXQt: Breeze icons (real icons), dark theme; the panel on the DESKTOP screen (DSI-2), not under the keyboard
mkdir -p $H/.config/lxqt
# ONE [General] section: appending a second one (as before) was ignored, so the dark icons never applied - the panel
# drew dark Breeze icons on its near-black bar ("the icons are really hard to see", 2026-11-06)
# + DARK MODE for every Qt app (request 2026-11-06: "switch to dark mode"): Fusion style with a dark palette
# icons (2026-11-07): the Linux Duo Bench theme (tools/linux/desktop/ldb-icons; inherits breeze-dark) when installed
IT=breeze-dark; [ -f /usr/share/icons/linuxduobench/index.theme ] && IT=linuxduobench
cat > $H/.config/lxqt/lxqt.conf <<EOF
[General]
__userfile__=true
icon_theme=$IT
theme=dark

[Qt]
style=Fusion

[Palette]
window_color=#202226
base_color=#17191c
alt_base_color=#202226
button_color=#2a2d32
window_text_color=#e8e8e8
text_color=#e8e8e8
button_text_color=#e8e8e8
highlight_color=#3d7ad6
highlighted_text_color=#ffffff
link_color=#6aa6ff
link_visited_color=#b08cff
EOF
# battery icon (lxqt-powermanagement, via upower: both BQ27742 gauges) - SHOW ONLY: no idle / lid / low-battery
# actions (a suspend would cut the USB link and the session)
printf '[General]\n__userfile__=true\nenableBatteryWatcher=true\npowerLowAction=0\nenableIdlenessWatcher=false\nenableLidWatcher=false\nshowIcon=true\nuseThemeIcons=true\n' > $H/.config/lxqt/lxqt-powermanagement.conf
# panel = LXQt's packaged default (/usr/share/lxqt/panel.conf) minus desktopswitch (labwc has no virtual desktops:
# it showed "n/a") and the X11-only tray, on DSI-2, with file manager / terminal / browser in quick launch
# the panel = a macOS-style DOCK on the right edge (lxqt/panel.conf in the repo; replaces the bottom bar)
tr -d '\r' < $S/lxqt/panel.conf > $H/.config/lxqt/panel.conf
chown -R $U:$U $H/Desktop $H/Downloads $H/.config/pcmanfm-qt $H/.config/lxqt
id $U
doas -C /etc/doas.conf -u root /usr/local/sbin/duo-session >/dev/null 2>&1 && echo "doas rule ok" || echo "doas check: $(doas -C /etc/doas.conf /usr/local/sbin/duo-session 2>&1)"
echo installed
