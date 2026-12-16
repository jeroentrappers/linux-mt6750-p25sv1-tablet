#!/bin/bash
# Unattended boot test of a mainline image, from stock Android back to stock Android.
#
#   1. Android up (adb, root): clear the expdb log area, write the image to recovery, reboot into it
#   2a. the kernel comes up: USB gadget appears -> collect the kernel log over telnet, ask it to reboot
#   2b. it fails: the board powers off and back on with the cable; catch-boot.sh reads RAM in the
#       preloader and sends the board back to Android (DA boot mode 1), no button needed
#   3. back on Android: read the expdb log, decode the RAM capture, write a summary
#
# usage: scripts/autotest.sh <image> <tag>        results in work/logs/<tag>* and work/catch/<tag>*
set -uo pipefail
cd "$(dirname "$0")/.."
IMG=${1:?image}; TAG=${2:?tag}
L=work/logs; mkdir -p $L work/catch
S=$L/$TAG-summary.txt; : > $S
say() { echo "[$(date +%T)] $*" | tee -a $S; }

android_up() {  # wait (up to $1 s) for Android with boot completed
  local end=$((SECONDS + $1))
  while [ $SECONDS -lt $end ]; do
    [ "$(timeout 5 adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ] && return 0
    sleep 3
  done; return 1
}
tablet_usb() { lsusb | grep -E "0e8d:|18d1:|0525:|1d6b:0104" | cut -c24-80 | tr '\n' ';'; }

android_up 300 || { say "Android not reachable over adb; nothing done"; exit 1; }
say "Android up; image $IMG ($(sha256sum < $IMG | cut -c1-16))"
scripts/readback.sh $TAG-before --clear >> $S 2>&1

scripts/catch-boot.sh $TAG > $L/$TAG-catch.out 2>&1 &
CATCH=$!
sleep 1
scripts/test-recovery.sh "$IMG" >> $S 2>&1 || { say "flash failed"; kill $CATCH; exit 1; }
say "rebooted into the test image"

# Watch: our kernel's gadget (0525:a4a2 g_ether / 1d6b:0104) means it booted; the catcher
# finishing means it failed and the board went back to Android.
OUTCOME=timeout
for i in $(seq 1 200); do
  sleep 3
  U=$(tablet_usb); [ "$U" != "${LAST:-}" ] && say "usb: [$U]"; LAST=$U
  if echo "$U" | grep -qE "0525:|1d6b:0104"; then OUTCOME=booted; break; fi
  if ! kill -0 $CATCH 2>/dev/null; then OUTCOME=failed; break; fi
done
say "outcome: $OUTCOME"

if [ $OUTCOME = booted ]; then
  sleep 15
  IF=$(ip -o link | grep -oE "enx02_?4d_?54[0-9a-f_]*|enx024d54000002" | head -1)
  say "gadget interface: ${IF:-none}; addresses: $(ip -o -4 addr show ${IF:-lo} 2>/dev/null | awk '{print $4}')"
  if timeout 20 bash -c "exec 3<>/dev/tcp/10.77.0.1/23" 2>/dev/null; then
    { sleep 2; echo "dmesg; echo __END__"; sleep 5; echo "reboot -f"; sleep 1; } \
      | timeout 20 busybox telnet 10.77.0.1 > $L/$TAG-dmesg-live.txt 2>&1 || true
    say "live dmesg: $(wc -l < $L/$TAG-dmesg-live.txt) lines -> $L/$TAG-dmesg-live.txt; asked to reboot"
  else
    say "no telnet at 10.77.0.1 (host side of usb0 not configured?); expdb log will have it"
    adb wait-for-device 2>/dev/null &  # nothing to do here: the catcher handles the return
  fi
  wait $CATCH 2>/dev/null
fi
wait $CATCH 2>/dev/null
say "catcher: $(tail -1 $L/$TAG-catch.out)"

if android_up 240; then
  say "back on Android ($(adb shell getprop ro.boot.bootreason | tr -d '\r'))"
  scripts/readback.sh $TAG >> $S 2>&1
else
  say "Android NOT back after 240 s: usb [$(tablet_usb)]; needs a hand"
fi
if ls work/catch/$TAG-*.bin >/dev/null 2>&1; then
  python3 -I scripts/decode-catch.py $TAG > $L/$TAG-catch-decoded.txt 2>&1
  grep -E "^==|fatal|ASSERT|assert|aee_wdt|pc:" $L/$TAG-catch-decoded.txt | head -20 >> $S
fi
say "done"
