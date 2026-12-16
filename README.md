# Debian 13 on mainline Linux for the P25sv1 MT6750 tablet

This repository ports mainline Linux to a cheap MT6750 tablet, to run Debian 13 with full hardware support. The tablet is sold on AliExpress under names like "VOVE Pad16-Pro" and "Pad6s-Pro".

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
| First mainline boot | In progress |

## How the tablet boots mainline

The stock lk bootloader loads the mainline kernel from the `recovery` partition, as in the upstream project. Stock Android stays installed as a fallback.

## License

Kernel patches and device trees: GPL-2.0, as the Linux kernel. Scripts and documentation: GPL-2.0-or-later unless a file says otherwise.
