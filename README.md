# Linux Duo Bench

> **Old branch (2026-11-07).** The current code, notes and install steps are on the `main` branch. The install steps here write
> to the phone's storage; `main` runs from RAM and writes nothing. Our only test phone is bricked, so nothing here is being tested.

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
- GPS: time and almanac injection work, but no satellite fix yet. Mobile data: the IPA data path works; calls, SMS
  and data with a SIM are untested.
- Haptics: the motor works (`buzz`), but Phosh does not use it yet (its feedbackd needs rumble support in the driver).
- Speaker: plays with Microsoft's own DSP tuning, made on the phone from its own files.
- Pen: untested.
- Windows on the phone is left alone (do not delete its partitions unless you mean to).

## License
- Kernel code (the patches in `tools/linux/kernel/series`, the panel and camera drivers): **GPL-2.0-only**, like Linux.
  Upstream patches keep their authors' copyright and license headers.
- Everything else we wrote (scripts, services, installer, tools): **GPL-2.0-or-later**, so GPL-3 projects can use it.
- Each file says which in its `SPDX-License-Identifier` line; [LICENSE](LICENSE) holds the GPL-2.0 text.

## Using this in another project
Other Surface Duo projects are welcome to take any part of this:
- **Kernel:** `tools/linux/kernel/series` is a plain `git am` series on top of v6.19 (`duo.config` is the config
  fragment). Every change is one commit with its own explanation, so single drivers or fixes can be picked out.
- **Userspace:** the files under `tools/linux/` (pmos/, desktop/, installer/, ...) are plain shell, Python and C with no
  build system of their own; most are OpenRC services and scripts that work on any distribution with small changes.
- **No vendor data:** nothing here contains firmware or tuning files. The phone's own firmware is read from its
  `modem_a` and `vendor_a` partitions at boot, so the same approach works for any distribution.
- Releases are tagged; each tag lists its changes, so updates can be pulled one release at a time.

## Credits
- Linux and the upstream series in `kernel/series` keep their authors (see each patch): HID-over-SPI (Microsoft / upstream
  spi-hid), WCN39xx power sequencing (Dmitry Baryshkov), SMB5 charger (Casey Connolly), fastrpc, ath10k and others.
- The Surface Duo digitizer driver is a port of Microsoft's GPL spi-hid v0.9 driver from their Surface Duo kernel.
- UEFI for the Duo: the WOA-Project (gus33000).
- postmarketOS, Alpine Linux, libcamera, PipeWire, GNOME Snapshot.
- The Linux Duo Bench penguin is inspired by **Tux**, created by **Larry Ewing** with The GIMP (see bootanim/CREDITS.md).

## How this was made
Engineered by Claude (Anthropic's AI) working on the phone end to end, with Bryson directing and testing.
