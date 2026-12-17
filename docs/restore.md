# Restoring the tablet to stock

How the P25sv1 tablet was put back to its factory state on 2026-12-17, after the Debian work. It needs the full partition backup taken **before** the bootloader unlock (mtkclient `rl`, kept offline: it holds the device's IMEI, serial and calibration data, so it is not in this repository). The steps run as root on the tablet's own Debian, which can write every eMMC partition.

## 1. Find what changed

Hash every partition on the device and every backup file, and only rewrite the ones that differ. On this tablet that was:

| Partition | Why it differed |
| --- | --- |
| `boot` | Magisk |
| `recovery` | our mainline kernel |
| `seccfg` | the unlock |
| `cache`, `expdb`, `metadata` | Debian fallback root, kernel logs, the data wipe for the partition split |
| `nvdata`, `protect1`, `protect2` | modem and device state Android updates while running |

`system`, `vendor`, `lk`, `lk2`, `nvram`, `proinfo`, `md1*`/`md3img`, `tee*` and the rest were byte-identical.

## 2. Write them back

For each differing partition: `blockdev --setrw` (our initramfs marks partitions read-only), `dd ... conv=fsync`, then compare its hash with the backup. Stop the kernel-log mirror (`p25sv1-disklog`) before writing `expdb`, or it overwrites it again.

## 3. Factory reset Android

- Zero the first 64 MiB of `userdata`.
- Write an Android bootloader message to `para` (MediaTek's misc partition): `command = "boot-recovery"`, `recovery = "recovery\n--wipe_data\n"` (32 + 32 + 768 bytes). lk then boots the stock recovery, which formats `userdata` at its full size and continues into Android.

## 4. Original partition table and flags

- `sgdisk --load-backup=<table saved before the split> /dev/mmcblk0` restores the original layout (the `debian` partition merged back into `userdata`). The primary GPT then matched the backup's `gpt.bin` byte for byte.
- `echo 0 > /sys/kernel/mt6755_pmic/boot_recovery`, so the next boot is a normal one.
- `seccfg` from the backup re-locks the bootloader (write it last, after everything else is stock).
- `sync; reboot -f`.

The first Android boot after this takes a long time (data encryption and app optimisation). To redo the port, unlock `seccfg` with mtkclient again and split `userdata` as in [storage.md](storage.md).
