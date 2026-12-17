#!/bin/bash
# Capture what a failed mainline boot left in RAM, with no output at all on screen or USB.
#
# Sequence after `adb reboot recovery`: preloader (the intended reboot, skipped) -> lk -> our kernel
# -> failure -> the board powers off -> preloader again (power-on for charging). This script waits
# for that second preloader and, through mtkclient's DA, only READS memory:
#   trace      kernel breadcrumb (last BMARK stage reached in head.S)
#   ramcon     forced RAM console: HEAD marker 0xb00c0000 + console ring 0xb00d0000
#   ramoops    pstore area
#   ramconsole MTK ram_console (lk/preloader reset reason)
#   logstore   preloader/lk log buffers (atf-log + log_store)
#   lkdtb      the DTB as lk passed it to the kernel (after its odmdtbo overlay and fixups)
# No pokes, no PMIC access, no eMMC writes. Ends with a DA reboot into normal Android. Decode with scripts/decode-catch.py <tag>.
#
# usage: scripts/catch-boot.sh <tag> [--now]
#   --now: catch the very next preloader (when the reboot was already done by hand)
set -uo pipefail
cd "$(dirname "$0")/.."
TAG=${1:?tag}; NOW=${2:-}
TOP=$PWD; O=$TOP/work/catch; mkdir -p "$O"
TRACE=$(python3 -I -c "
import sys
m={l.split()[2]:int(l.split()[0],16) for l in open('work/out/System.map') if l.split()[2] in ('bringup_trace','_text')}
print(hex(0x40080000 + m['bringup_trace'] - m['_text']))")
echo "trace at $TRACE"

pl() { for p in /sys/bus/usb/devices/*; do
         [ "$(cat $p/idVendor 2>/dev/null)" = 0e8d ] && [ "$(cat $p/idProduct 2>/dev/null)" = 2000 ] && return 0
       done; return 1; }

if [ "$NOW" != --now ]; then
  echo "waiting for the first preloader (intended reboot) to come and go"
  until pl; do sleep 0.05; done; echo "first preloader $(date +%T)"
  while pl; do sleep 0.05; done; echo "first preloader gone $(date +%T)"
fi

# CATCH_MODE=fastboot (default): no RAM capture; the preloader gets the FASTBOOT handshake, lk
# starts in fastboot mode, and `fastboot reboot` takes the board to Android. Reliable, and after a
# power-off the RAM is mostly lost anyway: the kernel side logs to expdb and the journal instead.
# CATCH_MODE=da: read RAM through mtkclient's DA (for failures inside lk, whose ATF watchdog dump
# survives in log_store), then a DA reboot; that last step has hung twice and may need the button.
if [ "${CATCH_MODE:-fastboot}" = fastboot ]; then
  echo "armed (fastboot): waiting for the next preloader $(date +%T)"
  timeout ${CATCH_TIMEOUT:-900} venv/bin/python scripts/mtk-session.py meta FASTBOOT > "$O/$TAG-mtk.log" 2>&1
  echo "meta FASTBOOT rc=$? $(date +%T)"; grep -iE "meta mode|error" "$O/$TAG-mtk.log" | tail -2
  for i in $(seq 1 30); do fastboot devices 2>/dev/null | grep -q fastboot && break; sleep 1; done
  if fastboot devices | grep -q fastboot; then
    # CATCH_TARGET=recovery (default since Android's userdata was reset: it has no adb any more)
    # reboots into the Debian kernel in recovery; android = normal boot
    echo "lk fastboot up after ${i}s; rebooting to ${CATCH_TARGET:-recovery}"
    fastboot getvar all 2>&1 | grep -iE "version-bootloader|unlocked|slot" | head -3
    if [ "${CATCH_TARGET:-recovery}" = android ]; then fastboot reboot 2>&1 | tail -1
    else
      [ -n "${CATCH_FLASH:-}" ] && fastboot flash recovery "$CATCH_FLASH" 2>&1 | tail -1
      fastboot reboot recovery 2>&1 | tail -1
    fi
  else
    echo "no fastboot device after 30 s"
  fi
  exit 0
fi

CMDS="da peek $TRACE 0x40 --filename $O/$TAG-trace.bin"
CMDS+=";da peek 0xb00c0000 0x20000 --filename $O/$TAG-marker-ramcon.bin"
CMDS+=";da peek 0x44410000 0xe0000 --filename $O/$TAG-ramoops.bin"
CMDS+=";da peek 0x44400000 0x10000 --filename $O/$TAG-ramconsole.bin"
CMDS+=";da peek 0x7ff80000 0x80000 --filename $O/$TAG-logstore.bin"
CMDS+=";da peek 0x44000000 0x80000 --filename $O/$TAG-lkdtb.bin"
CMDS+=";reset"   # DA shutdown in boot mode 1: straight back to Android, no KPOC, no button
echo "armed: mtkclient waits for the next preloader $(date +%T)"
MTK_BOOTMODE=1 timeout ${CATCH_TIMEOUT:-900} venv/bin/python scripts/mtk-session.py multi "$CMDS" > "$O/$TAG-mtk.log" 2>&1
rc=$?; echo "mtkclient rc=$rc $(date +%T)"; tail -5 "$O/$TAG-mtk.log"
ls -la "$O"/$TAG-*.bin 2>/dev/null
