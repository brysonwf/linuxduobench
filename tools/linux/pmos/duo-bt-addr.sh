#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Surface Duo (2026-11-07): give Bluetooth the phone's OWN address instead of the DT placeholder (local-bd-address
# 02:D0:05:00:00:01). Source: persist bluetooth/.bt_nv.bin = Qualcomm BT NV: [01 = one record][01 = BD_ADDR tag]
# [06 = length][6 bytes, LSB first]. Applied at runtime with btmgmt (adapter powered off for the change), read at
# boot, never stored or printed (a device identifier; public repo). Run as root after bluetoothd started.
part() { for d in /sys/class/block/sd*; do grep -q "^PARTNAME=$1\$" $d/uevent && echo ${d##*/}; done; }
P=/mnt/persist; mkdir -p $P
mountpoint -q $P || mount -o ro /dev/$(part persist) $P || exit 1
F=$P/bluetooth/.bt_nv.bin
[ -s $F ] || { echo "duo-bt-addr: no $F"; exit 0; }
A=$(od -An -tx1 -v $F | tr -d ' \n' | sed -n 's/^010106\(..\)\(..\)\(..\)\(..\)\(..\)\(..\)$/\6:\5:\4:\3:\2:\1/p' | tr a-f A-F)
[ -n "$A" ] || { echo "duo-bt-addr: unexpected bt_nv layout"; exit 0; }
for i in $(seq 1 20); do btmgmt info 2>/dev/null | grep -q "^hci0" && break; sleep 1; done
if btmgmt info 2>/dev/null | grep -qi "addr $A"; then echo "duo-bt-addr: already the phone's own address"; exit 0; fi
btmgmt power off > /dev/null 2>&1
btmgmt public-addr $A > /dev/null 2>&1
btmgmt power on > /dev/null 2>&1
# the controller re-initialises after a public-address change (firmware download again) - wait for it
for i in $(seq 1 15); do btmgmt info 2>/dev/null | grep -qi "addr $A" && { echo "duo-bt-addr: phone's own address applied"; exit 0; }; sleep 1; done
echo "duo-bt-addr: address change not confirmed after 15 s"
