#!/bin/sh
# Copy the Wi-Fi network(s) Android has saved into Debian's wpa_supplicant config, on the device
# (the passphrase never leaves the tablet). Writes /cache/debian/etc/wpa_supplicant/wpa_supplicant-wlan0.conf.
adb shell su -c "'
X=/data/misc/wifi/WifiConfigStore.xml
C=/cache/debian/etc/wpa_supplicant/wpa_supplicant-wlan0.conf
mkdir -p /cache/debian/etc/wpa_supplicant
{
  echo \"ctrl_interface=DIR=/run/wpa_supplicant GROUP=netdev\"
  echo \"update_config=1\"
  echo \"country=BE\"
  sed -n -e \"s|.*<string name=\\\"SSID\\\">\\(.*\\)</string>.*|network={\\n\\tssid=\\1|p\" \
         -e \"s|.*<string name=\\\"PreSharedKey\\\">\\(.*\\)</string>.*|\\tpsk=\\1\\n}|p\" \$X | sed \"s/&quot;/\\\"/g\"
} > \$C
chmod 600 \$C
grep -c ssid= \$C
'"
