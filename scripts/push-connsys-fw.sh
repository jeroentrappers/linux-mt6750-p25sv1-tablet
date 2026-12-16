#!/bin/sh
# Copy the device's own CONSYS firmware and NVRAM from stock Android into the Debian tree on
# /cache, on the device itself (nothing leaves the tablet, nothing is redistributed).
#   launcher patches + WMT_SOC.cfg -> /system/etc/firmware   (launcher -p path)
#   WIFI_RAM_CODE_6755, FM patch    -> /lib/firmware          (request_firmware)
#   NVRAM WIFI, BT_Addr             -> /etc/firmware/nvram
set -e
adb shell su -c "'
set -e
R=/cache/debian
mkdir -p \$R/system/etc/firmware \$R/usr/lib/firmware \$R/etc/firmware/nvram
cp /vendor/firmware/ROMv2_lm_patch_1_0_hdr.bin /vendor/firmware/ROMv2_lm_patch_1_1_hdr.bin \
   /vendor/firmware/WMT_SOC.cfg \$R/system/etc/firmware/
cp /vendor/firmware/WIFI_RAM_CODE_6755 /vendor/firmware/mt6627_fm_v1_patch.bin \
   /vendor/firmware/mt6627_fm_v1_coeff.bin \$R/usr/lib/firmware/
cp /mnt/vendor/nvdata/APCFG/APRDEB/WIFI /mnt/vendor/nvdata/APCFG/APRDEB/BT_Addr /mnt/vendor/nvdata/APCFG/APRDEB/WIFI_CUSTOM \$R/etc/firmware/nvram/
chmod 600 \$R/etc/firmware/nvram/*
sync
ls -l \$R/system/etc/firmware \$R/usr/lib/firmware \$R/etc/firmware/nvram | wc -l
'"
