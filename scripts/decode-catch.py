"""decode-catch.py <tag>: decode what scripts/catch-boot.sh read from RAM after a failed boot."""
import struct, subprocess, sys
from pathlib import Path

O = Path(__file__).resolve().parent.parent / 'work' / 'catch'
tag = sys.argv[1]
STAGES = {1: 'entry', 2: 'idmap', 3: 'init_kernel_el', 4: 'cpu_setup', 5: 'mmu on',
          6: 'early_map_kernel', 7: 'primary_switched', 8: 'start_kernel'}


def rd(name):
    p = O / f'{tag}-{name}'
    return p.read_bytes() if p.exists() else None


def strings(b, n=6):
    return subprocess.run(['strings', '-n', str(n)], input=b, capture_output=True).stdout.decode(errors='replace')


t = rd('trace.bin')
if t:
    v = struct.unpack('<Q', t[:8])[0]
    print(f'== kernel breadcrumb: {v} ({STAGES.get(v, "not reached / overwritten")})  raw {t[:16].hex()}')

m = rd('marker-ramcon.bin')
if m:
    print('== ramcon HEAD marker:', 'present' if m[:4] == b'HEAD' else f'absent ({m[:16].hex()})')
    r = m[0x10000:]
    mg, pos, size, wr = struct.unpack('<4I', r[:16])
    if mg == 0x4E4F4352 and 0 < size < 0x10000:
        data = r[16:16 + size]
        txt = (data[pos:] + data[:pos]) if wr else data[:pos]
        (O / f'{tag}-ramcon.txt').write_bytes(txt)
        print(f'== ramcon console ({len(txt)} bytes), tail:')
        print(txt[-4000:].decode('utf-8', 'replace'))
    else:
        print(f'== no ramcon console (magic {mg:#x})')

lk = rd('logstore.bin')
if lk:
    s = strings(lk, 4)
    (O / f'{tag}-logstore.txt').write_text(s)
    print(f'== preloader/lk log: {len(s.splitlines())} lines, tail:')
    print('\n'.join(s.splitlines()[-40:]))

rc = rd('ramconsole.bin')
if rc:
    print('== MTK ram_console strings:')
    print('\n'.join(strings(rc).splitlines()[:30]))

d = rd('lkdtb.bin')
if d:
    if d[:4] == b'\xd0\x0d\xfe\xed':
        size = struct.unpack('>I', d[4:8])[0]
        (O / f'{tag}-lk.dtb').write_bytes(d[:size])
        print(f'== DTB from lk at 0x44000000: {size} bytes -> work/catch/{tag}-lk.dtb')
    else:
        print('== no DTB at 0x44000000:', d[:16].hex())
