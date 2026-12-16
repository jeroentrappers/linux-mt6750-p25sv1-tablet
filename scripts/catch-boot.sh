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
