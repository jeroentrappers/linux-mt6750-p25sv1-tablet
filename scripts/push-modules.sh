#!/bin/bash
# From stock Android (adb + Magisk root): replace the kernel modules in /cache/debian with the
# ones from the last build (work/out/modules), so the Debian root matches the kernel under test.
set -euo pipefail
cd "$(dirname "$0")/.."
KVER=$(ls work/out/modules/lib/modules)
M=/cache/debian/usr/lib/modules
adb shell "su -c 'rm -rf $M/$KVER'"
tar -C work/out/modules/lib/modules --owner=0 --group=0 -czf - $KVER | adb exec-in "su -c 'tar -xzf - -C $M'"
adb shell "su -c 'ls $M/$KVER | head -3; du -sh $M/$KVER'"
