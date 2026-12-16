#!/bin/bash
# From stock Android: copy rootfs/ (the overlay) and the CONSYS userspace tools into the existing
# /cache/debian tree, and enable the overlay's services (without rebuilding the rootfs).
set -euo pipefail
cd "$(dirname "$0")/.."
R=/cache/debian
T=$(mktemp -d); trap 'rm -rf $T' EXIT
cp -a rootfs/. $T/
if [ -d work/connsys-tools ]; then
	mkdir -p $T/usr/local/sbin $T/usr/local/share/connsys
	cp work/connsys-tools/* $T/usr/local/sbin/
fi
tar -C $T --owner=0 --group=0 -czf - . | adb exec-in "su -c 'tar -xzf - -C $R'"
adb shell "su -c 'rm -f $R/etc/systemd/system/p25sv1-deadman.service $R/etc/systemd/system/sysinit.target.wants/p25sv1-deadman.service $R/usr/local/sbin/p25sv1-deadman'"
