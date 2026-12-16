# P25sv1 hardware inventory

Identified on 2026-12-16 from the running stock kernel (3.18.119): boot log, device tree, debugfs and the I2C device list. The stock firmware probes many alternative chips at boot; only the parts listed here answered.

## Parts and mainline driver status

| Function | Part | Bus and address | Mainline Linux driver | Work needed |
| --- | --- | --- | --- | --- |
| SoC | MT6750V/CT (MT6755 family) | — | Via the k50v1 patch set | Reuse |
| PMIC | **MT6351** (+ MT6176 RF transceiver) | PWRAP | None; the k50v1 `mt6755-pmic` driver targets MT6353 | **Port to MT6351**: regulators, RTC, power key, charger, fuel gauge, audio codec |
| External buck | MT6311 | I2C3 0x6b | `mt6311-regulator` | Device tree only |
| Panel | **ER88577**, BOE 10.1" IPS, 800×1280 (`er88577_h3_800x1280_dsi4l_vdo_boe_ips_10p1_rj`) | DSI, 4 lanes, video mode | None | **New DSI panel driver**; init sequence from stock lk |
| LCD bias | Unknown | I2C0 0x3e | Possibly `sgm3804` or similar | Identify the chip |
| Touchscreen | **Betterlife** (BTL) | I2C0 0x2c | None | **New input driver**; firmware and protocol from the stock kernel |
| Accelerometer | MSA311 | I2C1 0x62 | `iio/accel/msa311` | Device tree only |
| Flash LED | RT4505 | I2C1 0x63 | `leds-rt4505` | Device tree only |
| Charger | PSC5425E | I2C1 0x6a | Unknown | Identify the register map |
| Rear camera | Samsung **s5k5e3**, 5 MP | I2C2 0x10, AF at 0x0c | None | New sensor driver (last) |
| Front camera | GalaxyCore **gc2375h**, 2 MP | I2C2 0x20, AF at 0x12 | None | New sensor driver (last) |
| NFC | Unknown | I2C4 0x28 | — | No driver bound in stock either; probably not fitted |
| Wi-Fi, Bluetooth, GPS, FM | CONSYS_6755 | SoC-internal | Out-of-tree connsys modules from the k50v1 project | Reuse, then test |
| GPU | Mali-T860 | SoC-internal | `panfrost` | Reuse k50v1 work |
| Audio | MT6351 codec + SoC AFE | PWRAP + SoC | None | Port, after the PMIC |

## Comparison with the k50v1 board

The SoC, boot path, eMMC, microSD, USB, CONSYS and GPU match. The PMIC, panel, touchscreen and cameras all differ, so each needs new work.

## How each part was identified

- **PMIC:** boot log line `[PMIC] VCTCXO on MT6176 , OFF XO on MT6351`.
- **Panel:** `/sys/kernel/debug/mtkfb` reports `LCM Driver=[er88577_h3_800x1280_dsi4l_vdo_boe_ips_10p1_rj]`. The device tree's `atag,videolfb-lcmname` holds a placeholder and is not reliable.
- **Touchscreen:** the I2C device list shows `0-002c cap_touch_bl drv=betterlife_ts`; the Silead driver probes first and finds nothing at 0x40.
- **Cameras:** `/proc/driver/camsensor` reports `CAM[1]:s5k5e3_mipi_raw; CAM[2]:gc2375hmipirawsub`.
- **Other I2C parts:** bound drivers in `/sys/bus/i2c/devices/*/driver`.
