# Storage layout

The stock userdata partition (23.2 GiB, full-disk encrypted with a TEE-bound key) was split on
2026-12-17, with sgdisk from Debian:

| # | Name | Sectors | Size | Use |
| --- | --- | --- | --- | --- |
| 31 | cache | 11599872-12484607 | 432 MiB | Android cache; fallback Debian tree in `/cache/debian` |
| 32 | userdata | 12484608-25067519 | 6 GiB | Android data (same start and unique GUID as before) |
| 34 | debian | 25067520-61038558 | 17.2 GiB | Debian root (ext4, label `debian`) |
| 33 | flashinfo | 61038559-61071326 | 16 MiB | unchanged |

Android keeps its encryption footer in the `metadata` partition (`forcefdeorfbe=` in
`fstab.mt6755`). Both `metadata` and the start of userdata were zeroed, so Android formats and
re-encrypts userdata on its next boot (a factory reset; USB debugging is off afterwards).

Boot: stage 0 (initramfs) mounts the `debian` partition when it holds a system and has no
`/debian.noboot`; otherwise it uses `/cache/debian`. Images built with `NODEBPART=1
scripts/mkimage.sh` always use cache.

Test loop without Android: `scripts/deploy.sh <img>` writes the image to `recovery` from the
running Debian, sets the PMIC boot-to-recovery flag and reboots. A catcher waits for a second
preloader (a failed boot; stage 0 reboots by itself after 120 s without a handover), puts lk in
fastboot, flashes the last good image and runs `fastboot reboot recovery`. Never use `fastboot
boot` (lands in power-off charging) or `poweroff` (with USB power the board restarts into power-off
charging, reachable only with the power button).
