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
| Rear camera | 48 MP | 5 MP (s5k5e3 or gc5025) |
| Battery | 25,000 mAh | 4,000 mAh |
| Android | 16 | 10, security patch 2021-03-05, kernel 3.18.119 |

Board details from the stock kernel config (`kernel/stock.config`):

- Board project: `P25sv1_64_bsp` (Xunhu ODM)
- Panel driver candidates in lk: JD9365DA and ER88577 variants, all 800×1280 DSI 4-lane
- Touchscreen: Silead GSL at I2C 0x40; Focaltech SPI driver also built in
- Connectivity: `CONSYS_6755` (Wi-Fi, Bluetooth, GPS, FM)
- GPU: Mali-T860 (Midgard r29p0)
- PMIC: MT6351 or MT6353 with an MT6311 external buck; to be confirmed
- Camera sensors built in: s5k5e3, gc5025, sp250a, ov2680, gc2375h, bf3905, sp0a09

## Differences from the k50v1 board

| Part | k50v1 (upstream project) | P25sv1 (this tablet) |
| --- | --- | --- |
| Panel | JD9365D | JD9365DA or ER88577; to be confirmed |
| Touchscreen | Silead GSL3670 | Silead GSL at 0x40; model to be confirmed |
| PMIC | MT6353 | MT6351 or MT6353; to be confirmed |
| Cameras | OV8856, GC2365 | s5k5e3 or gc5025, plus a 2 MP front sensor |

## Status

| Component | Status |
| --- | --- |
| Bootloader unlock | Done (seccfg via mtkclient; the SoC has no secure boot) |
| Full partition backup | Done (kept offline, not in this repository) |
| Root on stock Android | Done (Magisk) |
| Panel and PMIC identification | Next |
| Board device tree | Not started |
| First mainline boot | Not started |

## How the tablet boots mainline

The stock lk bootloader loads the mainline kernel from the `recovery` partition, as in the upstream project. Stock Android stays installed as a fallback.

## License

Kernel patches and device trees: GPL-2.0, as the Linux kernel. Scripts and documentation: GPL-2.0-or-later unless a file says otherwise.
