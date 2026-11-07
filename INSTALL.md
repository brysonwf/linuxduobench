# Installing Linux Duo Bench on a Surface Duo 1

Every step was done on one phone and works there; nobody else has run this yet. Each step: **Do / Check / If it fails**.
⚠ = can lose data. For an AI agent: follow the hard rules first.

## Hard rules
- `fastboot --set-active=a` immediately before every `fastboot boot <img>`.
- Reset the running Linux only with `devmem 0x0c264000 w 0` (PS_HOLD); `reboot` hangs this phone.
- Never read display registers (`0x0ae0xxxx`) while the display is off; never touch the apps SMMU (`0x15000000`).
- Never unpack an archive with a `.` entry over a root filesystem; after any install `stat -c %a /` must be 755.
- Modem: low-power first, then online (the init does it) - never online straight from boot.
- Charging/battery work: check `/sys/class/power_supply/bq27742-*/temp` first; stop outside 15-35 °C.
- Ask the human before every ⚠ step.

## 0. You need
A Surface Duo 1 with an unlockable bootloader, a USB-C data cable, a Linux machine (or Windows with WSL Ubuntu) with
`fastboot`/`adb`, an aarch64 cross toolchain, `device-tree-compiler`, `grub-efi-arm64-bin`, `python3`, `git`, and a Linux
git tree with the `v6.19` tag.
**Boot prerequisite:** a UEFI that can start EFI programs from an ESP partition. Today that is the WOA-Project UEFI
("Secure Boot Disabled") with its partition layout; a layout without it is being researched. Get the image named
"Surface Duo (1st Gen) UEFI (Secure Boot Disabled) (Fast Boot)" (`uefi_nosb.img` inside) from the WOA-Project's own
releases (https://github.com/WOA-Project/SurfaceDuo-Releases/releases); it is not redistributed here.
A TWRP build for the Surface Duo is used as the recovery in steps 2 and 4.

## 1. Build the kernel
**Do:** `tools/linux/kernel/build.sh <this repo>` (applies `kernel/series` to v6.19, `make defconfig duo.config`).
The Linux tree is expected at `/root/linux` (set `LINUX_GIT=<path>` otherwise); a worktree is made next to it.
**Check:** ends with `KERNEL_BUILD_DONE`; `vmlinuz.efi` and `sm8150-microsoft-surface-duo.dtb` are in the build dir.

## 2. Files made from YOUR phone (never download or share these)
**Do:** `fastboot --set-active=a; fastboot boot twrp.img`, then in `adb shell`:
`mkdir -p /m && mount -o ro /dev/block/by-name/modem_a /m` (TWRP may only have
`/dev/block/platform/soc/1d84000.ufshc/by-name/modem_a`); on the PC `adb pull /m/image/ modem-image/`, then
`python3 -I tools/linux/mdt2mbn.py modem-image adsp adsp.mbn`. The partition is only read.
**Check:** `adsp.mbn` is a few MB. Keep `modem-image/` private (it is Qualcomm/Microsoft firmware).
Optional (camera): generate the IMX351 register tables from your phone's camera module data
(`tools/linux/camera/camx-mode-delta.py`); without them only the camera driver is skipped.

## 3. Build the workbench image
**Do:** `tools/linux/make-initramfs.sh <repo> base.cpio.gz adsp.mbn <your-ssh-key>.pub`, then
`tools/linux/initramfs-update-init.sh <repo> base.cpio.gz initramfs.cpio.gz`.
**Check:** about 28 `lib/duo/*.ko` inside, and `root/.ssh/authorized_keys` is not empty.

## 4. ⚠ Boot files on the ESP
**Do:** build GRUB (`tools/linux/make-esp-grub.sh`, keep only `EFI/Boot/bootaa64.efi`), boot a recovery
(`fastboot --set-active=a; fastboot boot twrp.img`), mount the ESP, keep the existing `EFI/Boot/bootaa64.efi` as a backup,
copy ours, and put `vmlinuz.efi`, `duo.dtb`, `initramfs.cpio.gz`, `bootanim.gz` and `tools/linux/grub/grub.cfg`
into `/duo/`. Every GRUB entry loads `bootanim.gz` as a second initrd, so it must exist: with the boot animation art,
build it with `tools/linux/bootanim/build-bootanim.sh`; without the art, use an empty one (the boot then shows the plain
splash): `printf '' | cpio -o -H newc | gzip > bootanim.gz`.
**Check:** md5 of every copied file matches; keep 40 MB free on the ESP.

## 5. First boot (RAM only - nothing on the disk changes)
**Do:** `fastboot --set-active=a; fastboot boot <uefi_nosb.img>`.
**Check:** a USB network appears; `ssh root@169.254.66.1 uname -r` answers; both panels light.
**If it fails:** the previous boot's console is saved on the ESP in `/duo/pstore/`.

## 6. ⚠ Install on its own partition
On the workbench: `duo-install status`, then `duo-install partition --new 15G` (or `--use <an unused partition>`), then
`duo-install install <linuxduobench-image.tar.zst> --key <your-key>.pub`. Every change backs up the GPT to the ESP and
asks you to type the partition name. Something broken later: `duo-install repair`.
**Check:** `duo-install status` shows the filesystem clean, `/` mode 755, and a GRUB entry "Linux Duo Bench".

## 7. Boot it
Pick "Linux Duo Bench" in the GRUB menu. **Check:** Phosh on both screens, and `duo-health` (as root) ends with
`0 FAIL(s)` - one line per driver/service/setting we rely on.

*Not published yet:* the `linuxduobench-image.tar.zst` that step 6 installs (a clean postmarketOS root with our
services, minus personal data). It is built from a working install with `tools/linux/installer/make-ldb-image.sh
<partition-label> <out.tar.zst> --release` (strips Wi-Fi/Bluetooth pairings, SSH keys, logs and device-derived
camera data, and checks for leaks). Until an image is published, the image comes from a phone that already runs it.
