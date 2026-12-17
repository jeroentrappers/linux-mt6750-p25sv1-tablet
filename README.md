# Debian 13 on mainline Linux for the P25sv1 MT6750 tablet

This repository ports mainline Linux to a cheap MT6750 tablet, to run Debian 13 with full hardware support. The tablet is sold on AliExpress under names like "VOVE Pad16-Pro" and "Pad6s-Pro".

> **Project state (2026-12-17): paused.** The tablet ran Debian 13 with Phosh on Linux 7.3.1 with the hardware listed under Status. It was then restored to its original stock state (procedure in [docs/restore.md](docs/restore.md)). Everything needed to redo the port is here: kernel patches, device tree, scripts and per-chip notes.

It builds on [pminervini/linux-mt6750-tablet](https://github.com/pminervini/linux-mt6750-tablet), which runs Linux 7.3.1 on a closely related MT6750 board (k50v1). This repository adds the device tree and driver changes for the P25sv1 board.

## Hardware

The tablet's stock firmware reports fake specifications. These are the real ones.

| Part | Advertised | Actual |
| --- | --- | --- |
| SoC | Snapdragon 8 Gen 3 | MediaTek MT6750 (MT6755 family), 8 cores |
| RAM | 24 GB | About 3 GB |
| Storage | 2 TB | 32 GB eMMC (31,268,536,320 bytes) |
| Screen | 1920×1200 | 800×1280 MIPI DSI, 10.1" |
| Rear camera | 48 MP | 5 MP (Samsung s5k5e3) |
| Front camera | 24 MP | 2 MP (GalaxyCore gc2375h) |
| Battery | 25,000 mAh | 4,000 mAh |
| Android | 16 | 10, security patch 2021-03-05, kernel 3.18.119 |

The board project is `P25sv1_64_bsp` (Xunhu ODM). The full parts list, with the mainline driver status of each part, is in [docs/hardware.md](docs/hardware.md).

## Differences from the k50v1 board

| Part | k50v1 (upstream project) | P25sv1 (this tablet) |
| --- | --- | --- |
| PMIC | MT6353 | MT6351 + MT6311 external buck |
| Panel | JD9365D | ER88577, BOE 10.1" IPS, DSI 4-lane video mode |
| Touchscreen | Silead GSL3670 | Betterlife (BTL) at I2C0 0x2c |
| Accelerometer | QMA6100P | MSA311 |
| Cameras | OV8856, GC2365 | s5k5e3 (5 MP), gc2375h (2 MP) |

## Roadmap

The long-term plan, phase by phase, is in [docs/ROADMAP.md](docs/ROADMAP.md).

## Status

| Component | Status |
| --- | --- |
| Bootloader unlock | Done (seccfg via mtkclient; the SoC has no secure boot) |
| Full partition backup | Done (kept offline, not in this repository) |
| Root on stock Android | Done (Magisk) |
| Hardware identification | Done ([docs/hardware.md](docs/hardware.md)) |
| Board device tree (stage 0) | Done ([dts/](dts/)) |
| First mainline boot (Linux 7.3.1, 8 CPUs, 3 GB, eMMC, USB network, framebuffer console) | Done |
| Debian 13 with systemd, ssh over USB | Done (root on a 17 GiB `debian` partition split off userdata; cache as fallback) |
| Unattended test loop | Done: [scripts/deploy.sh](scripts/deploy.sh) installs from Debian; a failed boot is caught at the preloader and lk fastboot restores the last good image |
| Recovery from kernel hangs | Done: the watchdog reset is a PMIC power cycle that used to end in power-off charging; the kernel now pre-sets the RTC "reboot" and "boot recovery" flags, so a hang comes back to Debian in about 80 s (patch 0117) |
| MT6351 PMIC: RTC, power key, battery voltage/temperature, charger detect | Done (temperature not calibrated yet) |
| I2C buses, MSA311 accelerometer, backlight (DISP_PWM) | Done |
| Touchscreen (new Betterlife BLT7xx6 driver) | Done: multi-touch events over the full 800×1280 panel |
| GPU: Mali-T860 MP2 with Panfrost (MFG power domain + clock glue) | Done: Mesa OpenGL ES 3.1 / OpenGL 3.1 (fixed 520 MHz, no DVFS yet) |
| Desktop: Phosh (Debian `phosh-tablet`), phoc rendering on Panfrost | Done (user `tablet`) |
| Display: KMS with page flips and vblank on lk's running pipeline (new `mt6755-lkfb`, OVL0 layer 0; ~57.5 Hz); blanking turns off backlight and layer | Done (phase A); panel sleep over DSI and full mediatek-drm next |
| Auto-rotation: MSA311 mount matrix (from stock direction 5), iio-sensor-proxy | Done (portrait/landscape axes from the stock config; signs not checked by eye) |
| Wi-Fi under NetworkManager (Phosh's Wi-Fi menu); saved network imported on the device | Done |
| Wi-Fi (CONSYS, MT6351 LDO port): connects at boot, DHCP, internet | Done |
| Bluetooth (CONSYS, VHCI bridge, BlueZ) | Done (scan works) |
| GPS, FM radio | Next (same CONSYS stack) |
| Audio: SPM AUDIO domain, new MT6755 AFE driver, MT6351 codec through a PMIC regmap bridge, GPIO speaker amp | Work in progress: the card registers and the AFE plays when driven by hand, but starting playback through ALSA hangs the SoC ([docs/chips/mt6755-audio.md](docs/chips/mt6755-audio.md#status-2026-12-17)) |
| Cameras, charger control (PSC5425E), LTE modem | Planned |

## How the tablet boots mainline

The stock lk bootloader loads the mainline kernel from the `recovery` partition, as in the upstream project. The RTC "boot recovery" flag (`/sys/kernel/mt6755_pmic/boot_recovery`, set by the kernel at every boot) makes every reboot come back to Linux; write 0 to it before a reboot to start Android once.

Debian lives on a 17 GiB `debian` partition split off the end of `userdata` ([docs/storage.md](docs/storage.md)); the first bring-up used `/cache/debian`, which the initramfs still accepts as a fallback. Android's `userdata` is encrypted with a key held by the TEE, which mainline cannot use.

```
scripts/build.sh                     # kernel, DTB, modules
scripts/mkimage.sh <tag>             # boot image for the recovery partition (checks the DTB first)
scripts/mkrootfs.sh                  # Debian 13 arm64 tree, no root or emulation needed
scripts/push-rootfs.sh               # (Android, adb root) tree into /cache/debian
scripts/autotest.sh <img> <tag>      # flash, boot, collect journal and dmesg over ssh, back to Android
scripts/deploy.sh <img>              # from a running Debian: modules + image, reboot, keep the last good image
```

On the first boot the initramfs runs the debootstrap second stage on the tablet itself. After a failure, `scripts/catch-boot.sh` catches the preloader as the board powers back on, starts lk in fastboot mode and reboots it into Android, so no buttons are needed. Kernel logs are mirrored to the unused `expdb` partition (`scripts/readback.sh`).

### Bring-up notes

- The upstream kernel-entry code writes MT6353 PMIC registers; this board has an MT6351, where those writes switch it off. They are behind `SERIAL_EARLYCON_RAM_MT6353_PMIC` (patch 0102), off here.
- lk adds its own `/reserved-memory` nodes for ram_console, pstore and minirdump and halts in `reserved_memory_conflict_check()` if the DTB declares overlapping regions. `scripts/check-dtb.py` refuses such DTBs.
- After an lk-level hang, ATF leaves a register dump in the `log_store` buffer (0x7ff80000), which survives the power cycle: `CATCH_MODE=da scripts/catch-boot.sh` reads it.

## License

Kernel patches and device trees: GPL-2.0, as the Linux kernel. Scripts and documentation: GPL-2.0-or-later unless a file says otherwise.
