#!/bin/bash
# Hardware report, run on the tablet under Debian (autotest pipes it over ssh): what the kernel
# found and bound, per subsystem. Read-only.
sec() { echo; echo "## $*"; }
sec kernel; uname -r; cat /proc/cmdline
sec "probe problems"; dmesg | grep -iE "probe.*fail|failed to|deferred|error -|timeout|unable to" | grep -v regulatory | tail -30
sec "deferred probes"; cat /sys/kernel/debug/devices_deferred 2>/dev/null || mount -t debugfs none /sys/kernel/debug 2>/dev/null && cat /sys/kernel/debug/devices_deferred 2>/dev/null
sec i2c; for d in /sys/bus/i2c/devices/*; do n=$(cat $d/name 2>/dev/null); drv=$(basename "$(readlink $d/driver 2>/dev/null)"); echo "$(basename $d) ${n} ${drv:--}"; done
sec iio; for d in /sys/bus/iio/devices/iio:device*; do [ -e "$d" ] || continue; echo "$(basename $d) $(cat $d/name)"; for f in $d/in_*_raw; do [ -e "$f" ] && echo "  $(basename $f)=$(cat $f 2>&1)"; done; done
sec input; grep -E "^N:|^H:" /proc/bus/input/devices
sec mmc; for h in /sys/class/mmc_host/mmc*; do echo "$(basename $h): $(ls $h | grep -E '^mmc[0-9]:' | tr '\n' ' ')"; done; lsblk -d -o NAME,SIZE,TYPE 2>/dev/null
sec power_supply; for p in /sys/class/power_supply/*; do [ -e "$p" ] && { echo "$(basename $p):"; grep -v "^DEVTYPE" $p/uevent | sed "s/^/  /"; }; done
sec rtc; for r in /sys/class/rtc/rtc*; do [ -e "$r" ] && echo "$(basename $r) $(cat $r/name) $(cat $r/date) $(cat $r/time) (system $(date -u +%F\ %T))"; done
sec pmic; dmesg | grep -iE "mt6755-pmic|betterlife|touch"; for r in 0x0AA2 0x0220 0x0F78; do echo $r > /sys/kernel/mt6755_pmic/reg 2>/dev/null && echo "$r: $(cat /sys/kernel/mt6755_pmic/reg)"; done
sec thermal; for z in /sys/class/thermal/thermal_zone*; do echo "$(cat $z/type) $(cat $z/temp)"; done
sec "leds/backlight"; ls /sys/class/leds 2>/dev/null; for b in /sys/class/backlight/*; do [ -e "$b" ] && echo "$(basename $b): brightness $(cat $b/brightness)/$(cat $b/max_brightness) actual $(cat $b/actual_brightness)"; done
sec modules; lsmod | sort
sec gpio; cat /sys/kernel/debug/gpio 2>/dev/null | head -20

sec gpu; ls /dev/dri 2>&1; dmesg | grep -iE "panfrost|mt6755-mfg" | head -12
sec wifi; systemctl is-active p25sv1-connsys wpa_supplicant@wlan0; iw dev wlan0 link 2>&1 | grep -E "Connected|SSID|signal|tx bitrate" | sed -E "s/(Connected to )[0-9a-f:]+/\1<bssid>/"; ip -4 -br addr show wlan0; ip route | head -3; ping -c 3 -W 3 -I wlan0 9.9.9.9 2>&1 | tail -2
sec bluetooth; ls /sys/class/bluetooth 2>&1; bluetoothctl show 2>/dev/null | grep -E "Powered|Name"
