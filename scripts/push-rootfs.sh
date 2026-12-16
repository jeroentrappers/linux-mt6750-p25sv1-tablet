#!/bin/bash
# From stock Android (adb + Magisk root): replace /cache/debian with the tree from mkrootfs.sh.
# Streams the tar, so the cache partition (432 MiB) needs no room for the archive itself.
# Android only uses /cache for OTA and recovery logs; nothing else there is touched.
set -euo pipefail
cd "$(dirname "$0")/.."
TAR=${1:-work/release/debian-trixie-p25sv1.tar.gz}
adb shell "su -c 'rm -rf /cache/debian /cache/debian.new && mkdir /cache/debian.new'"
adb exec-in "su -c 'tar -xzpf - -C /cache/debian.new'" < "$TAR"
# merged /usr links: toybox tar has dropped one before; recreate any that are missing
adb shell "su -c 'cd /cache/debian.new && for l in bin sbin lib; do [ -L \$l ] || ln -s usr/\$l \$l; done; ls -la bin sbin lib'"
adb shell "su -c 'mv /cache/debian.new /cache/debian && sync && ls /cache/debian && du -sh /cache/debian && df -h /cache | tail -1'"
