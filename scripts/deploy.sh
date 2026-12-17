#!/bin/bash
# Install a boot image from the running Debian (no Android, no adb): write it to the recovery
# partition over ssh, set the PMIC boot-to-recovery flag and reboot. A catcher stays armed: if the
# new kernel fails, the next preloader goes to lk fastboot, which flashes GOOD (the last image
# known to boot) into recovery and boots it.
# usage: scripts/deploy.sh <image> [good-image]
set -euo pipefail
cd "$(dirname "$0")/.."
IMG=$1; GOOD=${2:-$(cat work/release/GOOD 2>/dev/null || echo "$IMG")}
S=work/s.sh
# modules from the same build (work/out/modules), unless NOMODULES is set
if [ -z "${NOMODULES:-}" ] && [ -d work/out/modules/lib/modules ]; then
  KVER=$(ls work/out/modules/lib/modules)
  tar -C work/out/modules/lib/modules --owner=0 --group=0 -czf - $KVER | \
    $S "set -e; R=\$(uname -r); [ $KVER != \$R ] || { echo 'refusing to replace the running kernel modules'; exit 1; }
      rm -rf /usr/lib/modules/$KVER; tar -xzf - -C /usr/lib/modules; depmod $KVER
      # keep the running release, the new one and the GOOD fallback; drop other -bN builds
      keep=\"$KVER \$R $(basename "$(cat work/release/GOOD.kver 2>/dev/null || true)")\"
      for d in /usr/lib/modules/*-mt6750-b*; do case \" \$keep \" in *\" \$(basename \$d) \"*) ;; *) rm -rf \$d;; esac; done
      sync"
  echo "modules $KVER installed"
fi
$S 'cat > /tmp/new.img' < "$IMG"
$S "set -e; [ \$(stat -c %s /tmp/new.img) = $(stat -c %s "$IMG") ]
  P=/dev/disk/by-partlabel/recovery; blockdev --setrw \$P
  dd if=/tmp/new.img of=\$P bs=1M conv=fsync status=none; blockdev --setro \$P
  echo 1 > /sys/kernel/mt6755_pmic/boot_recovery; sync"
pkill -f "[m]tk-session.py meta" 2>/dev/null || true
# the catcher skips the first preloader (this reboot) and only acts on a second one (a failure)
(CATCH_TARGET=recovery CATCH_FLASH="$GOOD" scripts/catch-boot.sh deploy-$(date +%H%M%S) > work/catch/deploy-last.out 2>&1 &)
sleep 2
$S 'systemctl reboot' || true
echo "deployed $IMG (fallback $GOOD), waiting for ssh"
sleep 20
for i in $(seq 1 ${SSH_WAIT:-40}); do
  if $S true 2>/dev/null; then
    echo "up: $($S 'uname -r; uptime -p' | tr '\n' ' ')"
    # booted: the fallback must not fire on a later reboot; re-arm a plain catcher
    pkill -f "[m]tk-session.py meta" 2>/dev/null || true; pkill -f "[c]atch-boot.sh deploy" 2>/dev/null || true
    echo "$IMG" > work/release/GOOD; $S uname -r > work/release/GOOD.kver
    (CATCH_TARGET=recovery scripts/catch-boot.sh guard-$(date +%H%M%S) > work/catch/guard-last.out 2>&1 &)
    exit 0
  fi
  sleep 5
done
echo "no ssh: the catcher restores $GOOD on the next preloader (log work/catch/deploy-last.out)"
exit 1
