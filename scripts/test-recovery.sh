#!/bin/bash
# Write a test image to the tablet's `recovery` partition over adb (root via Magisk), verify it,
# and reboot into it once. The next normal boot is stock Android again.
# usage: scripts/test-recovery.sh work/release/boot-mainline-<tag>.img [--no-reboot]
# Restore stock recovery: scripts/test-recovery.sh backup/recovery.bin --no-reboot
# Adapted from test-recovery.sh in github.com/pminervini/linux-mt6750-tablet.
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=${1:?image}
P=/dev/block/platform/mtk-msdc.0/11230000.msdc0/by-name/recovery
SZ=$(stat -c %s "$IMG")
SHA=$(sha256sum "$IMG" | cut -d' ' -f1)
[ "$SZ" -le $((16 << 20)) ] || { echo "too big: $SZ"; exit 1; }
adb get-state >/dev/null
adb push "$IMG" /data/local/tmp/test.img >/dev/null
adb shell "su -c 'dd if=/data/local/tmp/test.img of=$P bs=1048576 2>/dev/null && sync && head -c $SZ $P | sha256sum'" \
  | grep -q "^$SHA" && echo "recovery written and verified ($SHA)" || { echo 'VERIFY FAILED'; exit 1; }
adb shell rm -f /data/local/tmp/test.img
[ "${2:-}" = --no-reboot ] && exit 0
echo "rebooting into recovery at $(date +%T)"
adb reboot recovery
