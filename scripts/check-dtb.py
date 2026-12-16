#!/usr/bin/env python3
"""check-dtb.py <dtb>: refuse DTBs that this board's lk would reject (BROM loop, then power-off).

1) the stock ODM overlay (dts/dtbo/p25sv1-ov0.dtbo) must apply: lk ASSERTs otherwise
2) the DTB must carry __symbols__ (built with dtc -@)
3) static /reserved-memory regions must not overlap lk's own mblock reservations

Adapted from check-dtb.py in github.com/pminervini/linux-mt6750-tablet; uses the kernel's own
dtc/fdtoverlay so no system device-tree-compiler package is needed.
"""
import re
import subprocess
import sys
import tempfile
from pathlib import Path

TOP = Path(__file__).resolve().parent.parent
TOOLS = TOP / 'work/out/scripts/dtc'
DTBO = TOP / 'dts/dtbo/p25sv1-ov0.dtbo'

# lk's reservations on this board (live /proc/device-tree/reserved-memory/mblock-*, boot.img load addresses)
LK = [
    (0x7ffc0000, 0x40000, 'log_store'), (0x44600000, 0x40000, 'atf'), (0x7ff80000, 0x40000, 'atf-log'),
    (0x7f1d0000, 0xdb0000, 'framebuffer'), (0x9fff0000, 0x10000, 'ccci_tag_mem'),
    (0x94000000, 0xa000000, 'ccci'), (0x8c000000, 0x20000, 'md_smem_ncache'),
    (0x44400000, 0x10000, 'ram_console'), (0x44410000, 0xe0000, 'pstore'), (0x444f0000, 0x10000, 'minirdump'),
    (0x44000000, 0x80000, 'dtb'), (0x40080000, 0x3200000, 'kernel'), (0x45000000, 0x1000000, 'ramdisk'),
]

dtb = sys.argv[1]
with tempfile.NamedTemporaryFile(suffix='.dtb') as t:
    r = subprocess.run([TOOLS / 'fdtoverlay', '-i', dtb, '-o', t.name, DTBO], capture_output=True, text=True)
    if r.returncode:
        sys.exit(f'FAIL overlay: {r.stderr.strip()}')

dts = subprocess.run([TOOLS / 'dtc', '-q', '-I', 'dtb', '-O', 'dts', dtb], capture_output=True, text=True, check=True).stdout
if '__symbols__ {' not in dts:
    sys.exit('FAIL no __symbols__')

rm = re.search(r'\n\treserved-memory \{(.*?)\n\t\};', dts, re.S)
bad = 0
for name, cells in re.findall(r'\n\t\t([\w@,-]+) \{[^{}]*?\breg = <([^>]*)>', rm.group(1) if rm else ''):
    v = [int(x, 16) for x in cells.split()]
    for i in range(0, len(v), 4):
        a, s = (v[i] << 32) | v[i + 1], (v[i + 2] << 32) | v[i + 3]
        for la, ls, ln in LK:
            if a < la + ls and la < a + s:
                print(f'FAIL {name} {a:#x}+{s:#x} overlaps lk {ln}')
                bad = 1
if bad:
    sys.exit(1)
print('dtb ok for lk: overlay applies, symbols present, no reserved-memory overlap')
