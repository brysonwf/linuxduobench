#!/bin/bash
# SPDX-License-Identifier: GPL-2.0-or-later
# Install workbench boot files on the Duo's ESP over SSH, verify each md5 against the local file, and only then
# reset (PS_HOLD -> fastboot; tools/linux/duo-autoboot.ps1, if running, boots the workbench again).
# usage: duo-install-ssh.sh <ssh-key> [--no-reset] <local-file>=<esp-name> ...
#   e.g. duo-install-ssh.sh artifacts/local/duo Image=Image sm8150-microsoft-surface-duo.dtb=duo.dtb
# Files land in \duo\ on the ESP (sda7). Never touches anything outside \duo\.
set -e
KEY=$1; shift
RESET=1; [ "$1" = --no-reset ] && { RESET=0; shift; }
HOST=${DUO_HOST:-root@169.254.66.1}
SSH="ssh -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=8"
SCP="scp -O -q -i $KEY -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"
$SSH $HOST 'mkdir -p /mnt/esp /tmp/inst; mountpoint -q /mnt/esp || mount -t vfat /dev/sda7 /mnt/esp; test -d /mnt/esp/duo'
ok=1
for pair in "$@"; do
  src=${pair%%=*}; dst=${pair#*=}
  want=$(md5sum "$src" | cut -d' ' -f1)
  $SCP "$src" "$HOST:/tmp/inst/$dst"
  got=$($SSH $HOST "cp /tmp/inst/$dst /mnt/esp/duo/$dst && sync && md5sum /mnt/esp/duo/$dst" | cut -d' ' -f1)
  if [ "$got" = "$want" ]; then echo "ok   $dst $got"; else echo "FAIL $dst local=$want esp=$got"; ok=0; fi
done
$SSH $HOST 'sync; umount /mnt/esp'
[ $ok = 1 ] || { echo "not resetting: md5 mismatch"; exit 1; }
if [ $RESET = 1 ]; then
  $SSH $HOST '(sleep 1; devmem 0x0c264000 w 0) >/dev/null 2>&1 </dev/null &'; echo "reset sent (PS_HOLD -> fastboot)"
fi
