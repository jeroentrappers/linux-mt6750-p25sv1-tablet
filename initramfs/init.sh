#!/bin/busybox sh
# Stage-0 init for the P25sv1 tablet: prove the mainline kernel boots, change nothing on the device.
#  - the whole eMMC is set read-only before anything else looks at it
#  - USB CDC Ethernet: tablet 10.77.0.1, laptop gets 10.77.0.2 by DHCP; telnet 10.77.0.1 for a shell
#  - everything is logged to /dev/kmsg, which lands in ramoops: after the reboot into Android
#    the log is in /sys/fs/pstore/console-ramoops
#  - stays up until the power button is held (no automatic reboot: on this board a reboot without
#    the PMIC power cycle turns the tablet off)

/bin/busybox mkdir -p /bin /sbin /usr/bin /usr/sbin /proc /sys /dev /tmp /pstore /etc
/bin/busybox --install -s
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mount -t tmpfs tmpfs /tmp
mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null
mount -t pstore pstore /pstore 2>/dev/null
mkdir -p /dev/pts && mount -t devpts devpts /dev/pts

log() { echo "<5>STAGE0: $*" > /dev/kmsg; echo "STAGE0: $*" > /dev/tty0; }
logf() { while IFS= read -r l; do log "$1 $l"; done; }

log "init up: $(cat /proc/version)"
log "cmdline: $(cat /proc/cmdline)"

# Keep the hardware watchdog fed (an unfed watchdog resets the SoC)
[ -e /dev/watchdog ] && watchdog -t 5 -T 31 /dev/watchdog && log "watchdog fed"
WDPID=$(pidof watchdog)

# eMMC read-only, except the log partition. Only partitions are flagged: a read-only flag on the
# whole-disk node would propagate to every partition, the log partition included.
# The log goes to "expdb" (MTK exception database, unused on this tablet, in the offline backup):
# a header line, then the full kernel log, rewritten every 2 s with fsync, so it survives the
# power-off this board does instead of a reboot. Read back on Android: scripts/readback.sh.
LOGPART=expdb
i=0; while [ ! -b /dev/mmcblk0 ] && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
if [ -b /dev/mmcblk0 ]; then
  # /dev/mmcblk0 shows up before its partitions are registered: wait for the table (cache)
  j=0; while ! grep -qs "PARTNAME=cache\$" /sys/class/block/mmcblk0p*/uevent && [ $j -lt 50 ]; do sleep 0.2; j=$((j+1)); done
  LP=$(grep -l "PARTNAME=$LOGPART\$" /sys/class/block/mmcblk0p*/uevent 2>/dev/null | head -1)
  LOGDEV=${LP:+/dev/$(basename $(dirname $LP))}
  CP=$(grep -l "PARTNAME=cache\$" /sys/class/block/mmcblk0p*/uevent 2>/dev/null | head -1)
  CDEV=${CP:+/dev/$(basename $(dirname $CP))}
  # "debian": the 17 GiB partition split off userdata (GPT edited 2026-12-17); root when present
  DP=$(grep -l "PARTNAME=debian\$" /sys/class/block/mmcblk0p*/uevent 2>/dev/null | head -1)
  DDEV=${DP:+/dev/$(basename $(dirname $DP))}
  for b in /dev/mmcblk0p* /dev/mmcblk0boot* /dev/mmcblk0rpmb; do
    [ -b "$b" ] && [ "$b" != "$LOGDEV" ] && [ "$b" != "$CDEV" ] && [ "$b" != "$DDEV" ] && blockdev --setro "$b"
  done
  if [ -n "$LOGDEV" ]; then
    # keep the previous boot's log (a failed boot's evidence) at 4 MiB before overwriting slot 0
    if dd if=$LOGDEV bs=4096 count=256 2>/dev/null | grep -q P25SV1-STAGE0-LOG; then
      dd if=$LOGDEV of=$LOGDEV bs=4096 count=256 seek=1024 conv=fsync 2>/dev/null
    fi
    (
      n=0
      while true; do
        n=$((n + 1))
        { echo "P25SV1-STAGE0-LOG seq=$n uptime=$(cut -d' ' -f1 /proc/uptime)"; dmesg; echo "P25SV1-STAGE0-END"; } > /tmp/disklog
        # pad to whole 4 KiB blocks so stale text from a longer earlier snapshot is overwritten
        dd if=/dev/zero bs=4096 count=8 2>/dev/null >> /tmp/disklog
        dd if=/tmp/disklog of=$LOGDEV bs=4096 conv=fsync 2>/dev/null
        sleep 2
      done
    ) &
    DISKLOG=$!
    log "kernel log mirrored to $LOGDEV ($LOGPART) every 2 s"
  else
    log "no $LOGPART partition: no disk log"
  fi
  log "eMMC present after ${i}s, all partitions but $LOGPART and cache read-only: $(blockdev --getsize64 /dev/mmcblk0) bytes"
  for f in name manfid date; do log "mmc0 $f=$(cat /sys/class/mmc_host/mmc0/mmc0:*/$f 2>/dev/null)"; done
  log "partitions: $(ls /sys/class/block | grep -c mmcblk0p)"
else
  log "NO eMMC after ${i}s"
fi

# Hardware facts the stock firmware lies about
log "cpus online: $(cat /sys/devices/system/cpu/online)"
grep -E "MemTotal|MemAvailable" /proc/meminfo | logf "mem:"
log "fb0: $(cat /sys/class/graphics/fb0/name 2>/dev/null) $(cat /sys/class/graphics/fb0/virtual_size 2>/dev/null)"
for z in /sys/class/thermal/thermal_zone*; do log "$(cat $z/type 2>/dev/null) $(cat $z/temp 2>/dev/null) mC"; done

# USB network
i=0; while ! ip link show usb0 >/dev/null 2>&1 && [ $i -lt 15 ]; do sleep 1; i=$((i+1)); done
if ip link show usb0 >/dev/null 2>&1; then
  ip addr add 10.77.0.1/24 dev usb0
  ip link set usb0 up
  cat > /etc/udhcpd.conf <<EOF
start 10.77.0.2
end 10.77.0.2
interface usb0
max_leases 1
option subnet 255.255.255.0
EOF
  touch /tmp/udhcpd.leases
  echo "lease_file /tmp/udhcpd.leases" >> /etc/udhcpd.conf
  udhcpd /etc/udhcpd.conf
  telnetd -l /bin/sh -p 23
  log "usb0 up after ${i}s: telnet 10.77.0.1"
else
  log "NO usb0 after ${i}s"
fi

# Errors and warnings from the kernel, once more at the end of the log
dmesg | grep -iE "error|fail|warn|unable|timeout" | tail -40 | logf "dmesg:"
log "stage 0 complete"

# Stage 1: Debian 13 from /cache/debian (scripts/mkrootfs.sh + push-rootfs.sh). The first boot
# runs the debootstrap second stage and the board setup; every boot then hands over to systemd.
# Any failure, or a file /cache/debian.noboot, keeps this stage-0 shell (telnet) instead.
R=/cache/debian
# set to 0 by mkimage.sh for fallback images: never use the debian partition
USE_DEBIAN_PART=1
# deadline: a stage 0 that has not handed over to systemd after 120 s reboots, so the host
# catcher (preloader -> fastboot) can restore a known-good image instead of a silent hang
( sleep 120; log "DEADLINE: no handover after 120 s, rebooting"; sync; sleep 3; reboot -f ) &
DEADLINE=$!
boot_debian() {
  [ -n "$CDEV" ] || { log "no cache partition"; return 1; }
  mkdir -p /cache && mount -t ext4 -o noatime "$CDEV" /cache || { log "cannot mount cache ($CDEV)"; return 1; }
  [ -e /cache/debian.noboot ] && { log "/cache/debian.noboot present: staying in stage 0"; return 1; }
  # root on the debian partition if it holds a system (and /debian.noboot is absent there);
  # otherwise the tree in cache
  if [ "$USE_DEBIAN_PART" = 1 ] && [ -n "$DDEV" ] && mkdir -p /droot && mount -t ext4 -o noatime "$DDEV" /droot; then
    if [ -x /droot/usr/lib/systemd/systemd ] && [ ! -e /droot/debian.noboot ]; then
      R=/droot; log "root: debian partition $DDEV ($(df -h /droot | tail -1 | awk '{print $3"/"$2}'))"
    else
      umount /droot; log "debian partition $DDEV has no system: root from cache"
    fi
  fi
  [ -d $R/debootstrap ] || [ -x $R/usr/lib/systemd/systemd ] || { log "no Debian tree in $R"; return 1; }
  # merged /usr: Android's toybox tar has been seen to drop one of these links
  for l in bin sbin lib; do [ -e $R/$l ] || { ln -s usr/$l $R/$l; log "restored /$l -> usr/$l"; }; done
  for d in proc sys dev dev/pts; do mount -o bind /$d $R/$d; done
  if [ -d $R/debootstrap ]; then
    log "first boot: debootstrap second stage (a few minutes)"
    if ! chroot $R /debootstrap/debootstrap --second-stage > /cache/debian-second-stage.log 2>&1; then
      log "second stage FAILED (/cache/debian-second-stage.log):"; tail -15 /cache/debian-second-stage.log | logf "  "
      return 1
    fi
    log "second stage done: $(df -h /cache | tail -1)"
  fi
  if [ -e $R/p25sv1-setup/setup.sh ]; then
    if ! chroot $R /bin/sh /p25sv1-setup/setup.sh > /cache/debian-setup.log 2>&1; then
      log "setup FAILED (/cache/debian-setup.log):"; tail -15 /cache/debian-setup.log | logf "  "
      return 1
    fi
    log "board setup done"
  fi
  for d in dev/pts dev sys proc; do umount $R/$d; done
  [ -x $R/usr/lib/systemd/systemd ] || { log "no systemd in $R"; return 1; }
  return 0
}
if boot_debian; then
  log "switching to Debian 13 (systemd); usb0 and ssh come from systemd-networkd and sshd"
  # stage-0 services off; the watchdog feeder is killed hard (no magic close), so the watchdog
  # stays armed until systemd takes it over (RuntimeWatchdogSec), or resets the board if it never does
  kill $DEADLINE $DISKLOG 2>/dev/null; killall udhcpd telnetd 2>/dev/null
  ip addr flush dev usb0 2>/dev/null
  kill -9 $WDPID 2>/dev/null
  mkdir -p /newroot && mount -o bind $R /newroot
  for d in dev proc sys; do mount --move /$d /newroot/$d; done
  exec switch_root /newroot /usr/lib/systemd/systemd
fi
# only an explicit debian.noboot keeps stage 0 up; any other failure is left to the deadline,
# which reboots into the catcher (known-good image) instead of a board nobody can reach
if [ -e /cache/debian.noboot ] || [ -e /droot/debian.noboot ]; then kill $DEADLINE 2>/dev/null; fi
log "staying in stage 0; telnet 10.77.0.1"
while true; do sleep 3600; done
