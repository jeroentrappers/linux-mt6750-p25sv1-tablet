#!/bin/bash
# After the tablet is back on stock Android: read the mainline boot log that the stage-0 initramfs
# mirrored to the "expdb" partition, and save it in work/logs/.
# usage: scripts/readback.sh <tag>     (add --clear to zero the log area afterwards)
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=${1:?tag}
P=/dev/block/platform/mtk-msdc.0/11230000.msdc0/by-name/expdb
mkdir -p work/logs
OUT=work/logs/$TAG-$(date +%Y%m%dT%H%M%S).txt
adb shell "su -c 'dd if=$P bs=4096 count=2560 2>/dev/null'" | tr -d '\000' \
  | sed -n '/^P25SV1-STAGE0-LOG/,/^P25SV1-STAGE0-END/p' > "$OUT"
if [ -s "$OUT" ]; then
  echo "$OUT: $(wc -l < "$OUT") lines, $(head -1 "$OUT")"
  grep -E "STAGE0:|Kernel panic|Oops|BUG:|Unable to handle" "$OUT" | tail -30 || true
else
  echo "no stage-0 log in expdb (init never ran, or the eMMC was not detected)"
  rm -f "$OUT"
fi
if [ "${2:-}" = --clear ]; then
  adb shell "su -c 'dd if=/dev/zero of=$P bs=4096 count=64 2>/dev/null && sync'" && echo "log area cleared"
fi
