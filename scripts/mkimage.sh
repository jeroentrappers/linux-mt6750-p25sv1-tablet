#!/bin/bash
# Pack the stage-0 initramfs and the mainline kernel into a boot image for the `recovery` partition.
# usage: scripts/mkimage.sh <tag>  -> work/release/boot-mainline-<tag>.img
# Adapted from mkimage.sh in github.com/pminervini/linux-mt6750-tablet.
#
# The stock boot.img of this board is header v2 and carries the DTB twice (appended to Image.gz
# and in the v2 DTB section); ours does the same, so lk finds our DTB whichever one it reads.
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=${1:?tag}
BUSYBOX=work/dl/busybox/x/usr/bin/busybox
BASE=backup/boot.bin
DTB=work/out/arch/arm64/boot/dts/mediatek/mt6750-p25sv1-tablet.dtb
KERNEL=work/out/arch/arm64/boot/Image.gz
R=work/initramfs-root
rm -rf $R && mkdir -p $R/{bin,proc,sys,dev,pstore,tmp,etc}
cp $BUSYBOX $R/bin/busybox
install -m 755 initramfs/init.sh $R/init
# NODEBPART=1: fallback image that ignores the debian partition (root from cache)
[ -n "${NODEBPART:-}" ] && sed -i 's/^USE_DEBIAN_PART=1/USE_DEBIAN_PART=0/' $R/init
(cd $R && find . | cpio -o -H newc --owner=0:0 --quiet | gzip -9) > work/initramfs.cpio.gz

python3 -I scripts/check-dtb.py $DTB || { echo "DTB REJECTED, not packing"; exit 1; }
mkdir -p work/release
OUTIMG=work/release/boot-mainline-$TAG.img
python3 -I - $KERNEL $DTB work/initramfs.cpio.gz $BASE $OUTIMG <<'EOF'
import hashlib, struct, sys
kern_gz, dtb_f, rd_f, base_f, out = sys.argv[1:6]
base = open(base_f, 'rb').read()
assert base[:8] == b'ANDROID!'
page = struct.unpack_from('<I', base, 36)[0]
hv = struct.unpack_from('<I', base, 40)[0]
assert hv == 2, f'expected header v2, got {hv}'
dtb = open(dtb_f, 'rb').read()
kernel = open(kern_gz, 'rb').read() + dtb          # appended DTB, as stock
ramdisk = open(rd_f, 'rb').read()
pad = lambda b: b + b'\0' * (-len(b) % page)
hdr = bytearray(base[:page])
struct.pack_into('<I', hdr, 8, len(kernel))         # kernel_size
struct.pack_into('<I', hdr, 16, len(ramdisk))       # ramdisk_size
struct.pack_into('<I', hdr, 24, 0)                  # second_size
struct.pack_into('<I', hdr, 1632, 0)                # recovery_dtbo_size
struct.pack_into('<Q', hdr, 1636, 0)                # recovery_dtbo_offset
struct.pack_into('<I', hdr, 1648, len(dtb))         # dtb_size (dtb_addr at 1652 kept from stock)
sha = hashlib.sha1()
for blob in (kernel, ramdisk, b'', b'', dtb):       # mkbootimg v2 id: kernel, ramdisk, second, dtbo, dtb
    sha.update(blob); sha.update(struct.pack('<I', len(blob)))
hdr[576:608] = sha.digest().ljust(32, b'\0')
img = bytes(hdr) + pad(kernel) + pad(ramdisk) + pad(dtb)
assert len(img) <= 16 << 20, f'image too big: {len(img)}'
open(out, 'wb').write(img)
print(f'{out}: kernel {len(kernel)} ramdisk {len(ramdisk)} dtb {len(dtb)} total {len(img)} '
      f'cmdline {bytes(hdr[64:576]).split(bytes(1))[0].decode()}')
EOF
sha256sum $OUTIMG
