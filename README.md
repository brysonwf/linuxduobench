# Linux Duo Bench

Mainline Linux for the **Microsoft Surface Duo (1st gen, SM8150)**: a RAM-booted workbench with every Duo driver, and
postmarketOS (Phosh on both screens) installed on its own partition.

**Status (2026-11): works on one phone; not yet tested on a second one.** Expect rough edges. Install: [INSTALL.md](INSTALL.md).

## What works
Both panels (DSC command mode), touch on both screens, speaker + microphones, Wi-Fi, Bluetooth, camera (IMX351 with
autofocus, flash LED, GPU image processing), video decode/encode (Venus), sensors (accelerometer, compass, hinge angle,
light/proximity), charger with temperature and skin-temperature limits, fuel gauges, the haptic motor, USB-C with HDMI out,
modem (low-power + online; GPS time/almanac injection works, no satellite fix yet), suspend, temperature limits from
the phone's own thermal configuration.

## What is here
- `tools/linux/kernel/` - mainline **v6.19** + a patch series (upstream series we carry + our commits) and the build
  script; the kernel config is part of the series (`make defconfig duo.config`).
- `tools/linux/` - the RAM workbench image (`initramfs/init`, `make-initramfs.sh`), GRUB config, the partition
  installer (`installer/duo-install.sh`), the boot animation player.
- `tools/linux/pmos/`, `desktop/`, `camera/`, `sensors/`, `modem/` - postmarketOS services and the userspace glue.

No firmware or vendor data is included: the system uses the files on your own phone's partitions at boot (all DSP
firmware is read from its modem_a partition; only the optional camera tables are made on a PC, from your own phone). Hardware parameters (panel init
sequences, charger and thermal limits, sensor channels) were derived from the phone's own configuration; no Microsoft
files are included.

## Known limitations
- GPS: time and almanac injection work, but no satellite fix yet. Mobile data: not ported (IPA); calls/SMS untested.
- Haptics: the motor works (`buzz`), but Phosh does not use it yet (its feedbackd needs rumble support in the driver).
- Pen: untested.
- A short thump at boot as the GUI starts (most likely the haptic motor, being investigated).
- Boots through the WOA-Project UEFI today; a boot path without it is being worked on.
- Windows on the phone is left alone (do not delete its partitions unless you mean to).

## License
GPL-2.0 ([LICENSE](LICENSE)) for everything in this repository. The patches in `tools/linux/kernel/series` keep their
authors' copyright and license headers.

## Credits
- Linux and the upstream series in `kernel/series` keep their authors (see each patch): HID-over-SPI (Microsoft / upstream
  spi-hid), WCN39xx power sequencing (Dmitry Baryshkov), SMB5 charger (Casey Connolly), fastrpc, ath10k and others.
- The Surface Duo digitizer driver is a port of Microsoft's GPL spi-hid v0.9 driver from their Surface Duo kernel.
- UEFI for the Duo: the WOA-Project (gus33000).
- postmarketOS, Alpine Linux, libcamera, PipeWire, GNOME Snapshot.
- The Linux Duo Bench penguin is inspired by **Tux**, created by **Larry Ewing** with The GIMP (see bootanim/CREDITS.md).

## How this was made
Engineered by Claude (Anthropic's AI) working on the phone end to end, with Bryson directing and testing.
