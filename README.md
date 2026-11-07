# Linux Duo Bench

Mainline Linux for the **Microsoft Surface Duo (1st gen, SM8150)**: a RAM-booted workbench with every Duo driver, and
postmarketOS (Phosh on both screens) installed on its own partition.

**Status (2026-11): works on one phone; not yet tested on a second one.** Expect rough edges. Install: [INSTALL.md](INSTALL.md).

## What works
Both panels (DSC command mode), touch on both screens, speaker + microphones, Wi-Fi, Bluetooth, camera (IMX351 with
autofocus, flash LED, GPU image processing), video decode/encode (Venus), sensors (accelerometer, compass, hinge angle,
light/proximity), charger with a temperature guard, fuel gauges, haptics, USB-C with HDMI out, modem (low-power + online;
GPS time/almanac injection works, no satellite fix yet), suspend.

## What is here
- `tools/linux/kernel/` - mainline **v6.19** + a patch series (upstream series we carry + our commits) and the build
  script; the kernel config is part of the series (`make defconfig duo.config`).
- `tools/linux/` - the RAM workbench image (`initramfs/init`, `make-initramfs.sh`), GRUB config, the partition
  installer (`installer/duo-install.sh`), the boot animation player.
- `tools/linux/pmos/`, `desktop/`, `camera/`, `sensors/`, `modem/` - postmarketOS services and the userspace glue.

No firmware or vendor data is included: the system uses the files on your own phone's partitions at boot, and the few
files that must be made on a PC are made from your own phone (see INSTALL.md).

## Credits
- Linux and the upstream series in `kernel/series` keep their authors (see each patch): HID-over-SPI (Microsoft / upstream
  spi-hid), WCN39xx power sequencing (Dmitry Baryshkov), SMB5 charger (Casey Connolly), fastrpc, ath10k and others.
- The Surface Duo digitizer driver is a port of Microsoft's GPL spi-hid v0.9 driver from their Surface Duo kernel.
- UEFI for the Duo: the WOA-Project (gus33000).
- postmarketOS, Alpine Linux, libcamera, PipeWire, GNOME Snapshot.
- The Linux Duo Bench penguin is inspired by **Tux**, created by **Larry Ewing** with The GIMP (see bootanim/CREDITS.md).

## How this was made
Engineered by Claude (Anthropic's AI) working on the phone end to end, with Bryson directing and testing.
