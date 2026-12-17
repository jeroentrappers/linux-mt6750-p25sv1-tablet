#!/bin/bash
# Debian 13 (trixie) arm64 root for the P25sv1, built without root and without emulation:
#   host:   debootstrap --foreign (download + unpack only) under fakeroot, plus kernel modules,
#           the board overlay (rootfs/) and a one-shot setup script, packed into one tar
#   tablet: the initramfs runs the second stage (real dpkg on the real CPU) and the setup once,
#           then boots it with systemd (initramfs/init.sh)
# The tar is extracted on Android into /cache/debian: scripts/push-rootfs.sh.
#
# usage: scripts/mkrootfs.sh            -> work/release/debian-trixie-p25sv1.tar.gz
set -euo pipefail
cd "$(dirname "$0")/.."
TOP=$PWD
DBS=$TOP/work/dl/debootstrap/x
[ -x $DBS/usr/sbin/debootstrap ] || {
  mkdir -p work/dl/debootstrap && (cd work/dl/debootstrap && apt-get download debootstrap && dpkg-deb -x debootstrap_*.deb x); }
MIRROR=${MIRROR:-http://deb.debian.org/debian}
PKGS=systemd-sysv,udev,dbus,libpam-systemd,kmod,iproute2,iputils-ping,openssh-server,procps,less,nano,ca-certificates,iw,wpasupplicant,wireless-regdb,bluez
W=$TOP/work/rootfs; T=$W/tree; OUT=$TOP/work/release/debian-trixie-p25sv1.tar.gz
KVER=$(ls work/out/modules/lib/modules)
rm -rf $W; mkdir -p $W work/release

fakeroot -s $W/fakeroot.state -- env PATH=/usr/sbin:/sbin:$PATH DEBOOTSTRAP_DIR=$DBS/usr/share/debootstrap \
  $DBS/usr/sbin/debootstrap --foreign --arch=arm64 --variant=minbase --include=$PKGS \
  trixie $T $MIRROR > $W/debootstrap.log 2>&1 || { tail -20 $W/debootstrap.log; exit 1; }

fakeroot -i $W/fakeroot.state -s $W/fakeroot.state -- bash -euo pipefail -c "
  mkdir -p $T/usr/lib/modules $T/p25sv1-setup/overlay $T/etc/dpkg/dpkg.cfg.d
  # small root (432 MiB cache partition): no docs, man pages or translations, now or later
  printf '%s\n' 'path-exclude=/usr/share/doc/*' 'path-include=/usr/share/doc/*/copyright' \
    'path-exclude=/usr/share/man/*' 'path-exclude=/usr/share/info/*' \
    'path-exclude=/usr/share/locale/*' 'path-include=/usr/share/locale/locale.alias' \
    > $T/etc/dpkg/dpkg.cfg.d/01-p25sv1-nodoc
  find $T/usr/share/doc -mindepth 2 ! -name copyright -delete 2>/dev/null || true
  rm -rf $T/usr/share/man/* $T/usr/share/info/* $T/usr/share/locale/*/
  cp -a $TOP/work/out/modules/lib/modules/$KVER $T/usr/lib/modules/
  cp -a $TOP/rootfs/. $T/p25sv1-setup/overlay/
  install -m 0644 $TOP/work/ssh/p25sv1_ed25519.pub $T/p25sv1-setup/authorized_keys
  install -m 0755 /dev/stdin $T/p25sv1-setup/setup.sh <<'EOF'
#!/bin/sh
# Runs once, in a chroot on the tablet, right after the debootstrap second stage.
set -e
cp -a /p25sv1-setup/overlay/. /
install -d -m 0700 /root/.ssh
install -m 0600 /p25sv1-setup/authorized_keys /root/.ssh/authorized_keys
echo 'deb http://deb.debian.org/debian trixie main contrib non-free-firmware' > /etc/apt/sources.list
systemctl enable systemd-networkd.service p25sv1-disklog.service ssh.service p25sv1-connsys.service
systemctl mask systemd-networkd-wait-online.service
passwd -l root
depmod -a $KVER
apt-get clean
rm -rf /p25sv1-setup
EOF
  chown -R 0:0 $T/usr/lib/modules $T/p25sv1-setup
  tar -C $T --numeric-owner -czf $OUT .
"
echo "$OUT: $(du -h $OUT | cut -f1) (tree $(du -sh $T 2>/dev/null | cut -f1)), kernel modules $KVER"
sha256sum $OUT
