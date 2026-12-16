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

# eMMC read-only, except the log partition. Only partitions are flagged: a read-only flag on the
# whole-disk node would propagate to every partition, the log partition included.
# The log goes to "expdb" (MTK exception database, unused on this tablet, in the offline backup):
# a header line, then the full kernel log, rewritten every 2 s with fsync, so it survives the
# power-off this board does instead of a reboot. Read back on Android: scripts/readback.sh.
LOGPART=expdb
i=0; while [ ! -b /dev/mmcblk0 ] && [ $i -lt 20 ]; do sleep 1; i=$((i+1)); done
if [ -b /dev/mmcblk0 ]; then
  LP=$(grep -l "PARTNAME=$LOGPART\$" /sys/class/block/mmcblk0p*/uevent 2>/dev/null | head -1)
  LOGDEV=${LP:+/dev/$(basename $(dirname $LP))}
  for b in /dev/mmcblk0p* /dev/mmcblk0boot* /dev/mmcblk0rpmb; do
    [ -b "$b" ] && [ "$b" != "$LOGDEV" ] && blockdev --setro "$b"
  done
  if [ -n "$LOGDEV" ]; then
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
    log "kernel log mirrored to $LOGDEV ($LOGPART) every 2 s"
  else
    log "no $LOGPART partition: no disk log"
  fi
  log "eMMC present after ${i}s, all partitions but $LOGPART read-only: $(blockdev --getsize64 /dev/mmcblk0) bytes"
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
log "stage 0 complete; hold the power button to turn the tablet off"
while true; do sleep 3600; done
