# Roadmap: full hardware support on mainline Linux for the P25sv1 tablet

The goal is Debian 13 on a current mainline kernel, with every chip on the board supported: display, touch, Wi-Fi, Bluetooth, GPS, audio, cameras, charging, sensors, suspend, and the LTE modem with calls and SMS. Every finding is documented here, and every kernel change is kept as a reviewable patch so it can be sent upstream.

Status on 2026-12-16: phase 0 is done, phase 1 is in progress (first mainline boot).

## Principles

1. **Never brick, never guess.** Stock Android stays bootable until Debian is self-sufficient. Mainline boots once from the `recovery` partition, and the next boot falls back to Android. A full partition backup exists offline, and mtkclient can always reach the SoC, because secure boot is off.
2. **No PMIC writes without a verified register map.** The board's PMIC is MT6351. The k50v1 work targets MT6353, and its register addresses do not carry over. Every PMIC register we write is first read on stock Android and documented.
3. **Measure on stock first.** For each chip, record what the stock 3.18 kernel does (registers, GPIOs, clocks, init sequences, I2C traffic) before writing the mainline driver. Those records go in `docs/chips/`.
4. **Mainline style from the start.** Drivers use mainline frameworks (MFD, regulator, DRM, ASoC, IIO, input, power-supply, V4L2), with device-tree bindings. No ports of vendor code that cannot be upstreamed.
5. **No vendor blobs in this repository.** Firmware (Wi-Fi, touch, modem, GPU, audio DSP) is extracted from the user's own device by scripts in `scripts/`. Only our own code and documentation are published.
6. **One patch per logical change**, kept in `patches/` as `git format-patch` output on top of the k50v1 patch set.

## Where each part stands

| Part | Chip | Mainline today | Phase |
| --- | --- | --- | --- |
| CPU, SMP, eMMC, USB device, microSD | MT6750 | k50v1 patch set | 1 |
| Framebuffer console | lk's framebuffer | `simple-framebuffer` | 1 |
| Watchdog, SoC thermal | MT6750 | k50v1 patch set | 1 |
| PMIC: regulators, RTC, power key, ADC | MT6351 | None | 2 |
| External CPU buck | MT6311 | `mt6311-regulator` | 2 |
| Charger | PSC5425E (I2C1 0x6a) | Unknown; identify register map | 2 |
| Fuel gauge | MT6351 coulomb counter | None | 2 |
| Panel | ER88577, BOE 10.1" IPS, DSI 4-lane video | None | 3 |
| LCD bias | NT50358 (I2C0 0x3e), per stock panel name | Check | 3 |
| Display pipeline | MT6755 DISP (OVL, RDMA, DSI) | `mediatek-drm` covers related SoCs | 3 |
| Backlight | DISP_PWM | k50v1 patch set | 3 |
| GPU | Mali-T860 | `panfrost` | 3 |
| Touchscreen | Betterlife (I2C0 0x2c) | None | 4 |
| Accelerometer | MSA311 (I2C1 0x62) | `msa311` | 4 |
| Volume keys | MT6755 keypad | `mtk-kpd` | 4 |
| Flash LED | RT4505 (I2C1 0x63) | `leds-rt4505` | 4 |
| Vibrator | MT6351 LDO | `regulator-haptic` | 4 |
| Wi-Fi, Bluetooth, GPS, FM | CONSYS_6755 | Out-of-tree modules (k50v1) | 5 |
| Audio | MT6351 codec + MT6755 AFE | None | 6 |
| Headset detection | ACCDET | None | 6 |
| CPU frequency, idle, suspend | MT6755 SPM, MT6311 | Partial (k50v1) | 7 |
| Rear camera | Samsung s5k5e3, 5 MP | None | 8 |
| Front camera | GalaxyCore gc2375h, 2 MP | None | 8 |
| Camera interface | MT6755 SENINF + ISP | None | 8 |
| LTE modem, calls, SMS | MT6750 modem via CCCI | None | 9 |

## Phases

### Phase 0: foundation (done)

- Full partition backup, including preloader, `nvram` and `nvdata`.
- Bootloader unlocked through `seccfg`; Magisk root on stock Android.
- Hardware inventory: [hardware.md](hardware.md).
- Build tooling: kernel v7.3.1 plus the k50v1 patch set, board DTS, overlay parking nodes generated from this board's own `odmdtbo`, DTB checker, image packer, flash script.

### Phase 1: first boot and a Debian base system

Goal: Debian 13 boots from eMMC with a console, USB networking and SSH, while Android remains the fallback.

1. **Stage-0 boot (in progress).** Minimal kernel from `recovery`: CPUs, eMMC read-only, USB CDC Ethernet, framebuffer console, ramoops log. Exit: log shows 8 CPUs, 3 GiB RAM, eMMC detected, `usb0` up.
2. **Storage plan (decision needed).** Either keep Android and put Debian in a directory on `userdata` (as k50v1 does), or remove Android and give Debian the whole 23 GB `userdata` partition. Recommendation: keep dual boot until phase 5, then decide.
3. **Debian 13 root filesystem.** Build an arm64 rootfs with `debootstrap` on the laptop, then copy it to the tablet. Kernel modules are packaged as a `.deb`.
4. **Boot selection.** Adopt the k50v1 one-shot mechanism (BCB in `para`, health check after 60 s, automatic fallback to Android).

Exit criteria: SSH into Debian over USB; a reboot lands in Android, and a deliberate boot lands in Debian.

### Phase 2: power (PMIC MT6351, charger, battery)

Everything else depends on PMIC regulators, so this comes before display, audio and modem.

1. **Register map.** Collect it from three sources: live reads through the PMIC wrapper on stock Android (root, `/dev/mem` or a small kernel module), the stock 3.18 kernel binary (symbols and register tables from `/proc/kallsyms`), and public GPL kernel releases from other vendors' MT6351 devices.
2. **MFD driver** `mt6351`: regulators (bucks and LDOs, with the voltages stock uses), RTC, power key, AUXADC, interrupts. The k50v1 `mt6755-pmic` driver is the structural template.
3. **MT6311** external buck via the mainline driver.
4. **Charger PSC5425E.** Identify its register map. It may be a clone of a TI bq2415x or SGMicro part; dump its registers on stock and compare.
5. **Fuel gauge** from the MT6351 coulomb counter, as k50v1 did for MT6353.
6. **Power off and reboot** through the PMIC, including the eMMC power cycle that avoids the BROM loop after a warm reset.

Exit criteria: charging works with temperature limits, battery percentage is accurate, power key and RTC work, clean power-off.

### Phase 3: display and GPU

1. **Panel init sequence.** Extract the ER88577 command table from `lk.bin` (the `er88577_h3_800x1280_dsi4l_vdo_boe_ips_10p1_rj` driver) and from the stock kernel. Document timings, lane count and reset sequence.
2. **Panel driver** `panel-er88577` (DRM MIPI DSI panel) and the NT50358 LCD bias.
3. **Display pipeline.** Add MT6755 data to `mediatek-drm` (OVL, RDMA, color, DSI, MIPI TX PHY), modelled on supported SoCs of the same generation.
4. **GPU.** Panfrost on Mali-T860 with DVFS once the PMIC regulator for the GPU exists.

Exit criteria: the panel turns on and off under mainline without lk's help; Wayland desktop with GPU acceleration.

### Phase 4: input and sensors

1. **Betterlife touchscreen.** Document the protocol from the stock driver (I2C traffic captures on stock and disassembly of the built-in driver), then write an input driver. Firmware is extracted from the stock kernel by a script.
2. **MSA311 accelerometer**, **RT4505 flash LED**, **volume keys**, **vibrator**: device-tree work on existing drivers.

Exit criteria: multitouch, auto-rotation, volume keys, vibration.

### Phase 5: Wi-Fi, Bluetooth, GPS, FM

1. Port the k50v1 out-of-tree CONSYS modules to this board; firmware and NVRAM from our own partitions.
2. Package them as DKMS for Debian.
3. Long term: the vendor Wi-Fi stack will not be accepted upstream. Investigate whether the CONSYS Wi-Fi core matches a chip that `mt76` supports.

Exit criteria: Wi-Fi with WPA2/WPA3, Bluetooth audio and input devices, GPS fix.

### Phase 6: audio

1. ASoC platform driver for the MT6755 AFE, modelled on supported MediaTek AFE drivers.
2. Codec driver for the MT6351 audio part (needs phase 2).
3. Speaker amplifier, headset jack (ACCDET), microphones.
4. UCM profile for PipeWire.

Exit criteria: speaker, headphones and microphone work in PipeWire; jack detection.

### Phase 7: power management

1. CPU frequency scaling with the MT6311 buck and MT6755 OPP tables.
2. CPU idle states and system suspend through SPM.
3. Runtime power management for display, GPU, Wi-Fi.

Exit criteria: suspend and resume with wakeup on power key and touch; idle power close to stock.

### Phase 8: cameras

1. Sensor drivers for s5k5e3 and gc2375h (V4L2 subdevices), plus the autofocus motor.
2. MT6755 SENINF (camera serial interface) driver; the full ISP is out of scope at first.
3. libcamera with the software ISP for usable images.

Exit criteria: both cameras deliver frames through libcamera.

### Phase 9: LTE modem, calls and SMS

1. Document how stock loads the modem firmware (`md1img`, `md3img`) and how CCCI exposes AT, data and audio channels.
2. Write a minimal mainline CCCI driver: firmware load, shared memory, AT command TTYs, data channel as a network device. Reuse the modem's own signed firmware unchanged.
3. ModemManager support for the AT channels: SMS, mobile data, call control.
4. Call audio routing between modem and MT6351 codec (needs phase 6).

Exit criteria: send and receive SMS, mobile data, voice calls with audio, in a phone shell such as Phosh.

### Phase 10: Debian integration and release

1. Installer: an image plus a script that installs to the tablet from a laptop, including firmware extraction from the device.
2. Kernel and DKMS packages, updated with each mainline stable release.
3. Documentation for other owners of this tablet.

### Phase 11: upstream

Send clean patch series to the linux-mediatek and subsystem mailing lists as parts stabilise: board DTS, MT6351 MFD, panel, touchscreen, sensor drivers, CCCI. Upstream review is the best long-term test of the code.

## Dependencies

- Phase 2 (PMIC) blocks phases 3, 6, 7 and 9 in full; most later work needs its regulators.
- Phase 6 (audio) blocks voice calls in phase 9.
- Phase 3 (display) and phase 4 (touch) are needed for a usable tablet, not for development, which runs over USB.

## Risks

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Wrong PMIC register write | Dead rail, no boot, or battery damage | Read-only mapping first; every write documented and tested one at a time |
| lk rejects a DTB | BROM loop, then power-off | `check-dtb.py` before every image; recovery boot only; mtkclient restore |
| Warm reboot hangs in BROM loop | Long press on power needed | Phase 2 implements the eMMC power cycle |
| No documentation for Betterlife, PSC5425E, CCCI | Slow reverse engineering | Capture stock behaviour first; check GPL kernel releases of other devices |
| Vendor firmware licences | Cannot redistribute | Extraction scripts only |

## How findings are published

- `docs/hardware.md`: the parts list.
- `docs/chips/<chip>.md`: one file per chip with register maps, init sequences, GPIOs and how each fact was found.
- `patches/`: kernel patches on top of the k50v1 set.
- `dts/`: the board device tree and generated overlay parking nodes.
- `scripts/`: build, pack, check, flash and firmware extraction.
- README status table: updated at the end of every milestone.

Raw logs and partition dumps never go into this repository: they contain the device's serial number and IMEI.
