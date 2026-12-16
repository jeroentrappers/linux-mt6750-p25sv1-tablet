#!/bin/bash
# Read MT6351 PMIC registers on stock Android through the vendor's pmic_access file.
# Read-only: the file reads when given an address alone ("addr value" would write; never sent here).
# usage: scripts/pmic-peek.sh 0x200 0x21c ...   ->  "0x0200 = 0x5140"
set -euo pipefail
[ $# -gt 0 ] || { echo "usage: $0 addr..."; exit 1; }
CMD='f=/sys/devices/platform/mt-pmic/pmic_access;'
for a in "$@"; do
  h=$(printf '%x' $((a)))
  [[ $h =~ ^[0-9a-f]+$ ]] || exit 1
  CMD+=" echo $h > \$f; echo $h \$(cat \$f);"
done
adb shell "su -c '$CMD'" | tr -d '\r' | while read -r a v; do printf '0x%04x = 0x%04x\n' 0x$a $v; done
