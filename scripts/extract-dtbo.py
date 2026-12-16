#!/usr/bin/env python3
"""extract-dtbo.py <odmdtbo.bin> <outdir>: split an Android DTBO table (or a bare DTB) into ovN.dtbo files."""
import struct
import sys
from pathlib import Path

DTBO_MAGIC = 0xD7B7AB1E
FDT_MAGIC = 0xD00DFEED

src, outdir = Path(sys.argv[1]), Path(sys.argv[2])
data = src.read_bytes()
outdir.mkdir(parents=True, exist_ok=True)
magic = struct.unpack_from('>I', data, 0)[0]

if magic == FDT_MAGIC:
    size = struct.unpack_from('>I', data, 4)[0]
    (outdir / 'ov0.dtbo').write_bytes(data[:size])
    print(f'bare FDT, {size} bytes -> ov0.dtbo')
elif magic == DTBO_MAGIC:
    total, hdr, esize, count, eoff, page, ver = struct.unpack_from('>7I', data, 4)
    print(f'DTBO table v{ver}: {count} entries, total {total} bytes')
    for i in range(count):
        dt_size, dt_off, dt_id, dt_rev = struct.unpack_from('>4I', data, eoff + i * esize)
        blob = data[dt_off:dt_off + dt_size]
        assert struct.unpack_from('>I', blob, 0)[0] == FDT_MAGIC, f'entry {i}: not an FDT'
        (outdir / f'ov{i}.dtbo').write_bytes(blob)
        print(f'entry {i}: id {dt_id:#x} rev {dt_rev:#x}, {dt_size} bytes -> ov{i}.dtbo')
else:
    sys.exit(f'unknown magic {magic:#x}')
