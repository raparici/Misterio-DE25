#!/usr/bin/env python3
# jic-sections.py <a.jic|a.hps.rbf> <b.jic|b.hps.rbf> -- compare two Agilex 5 HPS-first QSPI images section by section.
#
# Ruben Aparicio (@raparici). Read-only; never flashes anything.
#
# Layout observed on Quartus 26.1.1 images of the DE25-Nano (not taken from a manual; check it on another version):
#   .jic   = "JIC" header (0xA4 bytes) + the 16 MiB MT25QU128 flash image, every byte bit-reversed, + a trailer.
#   flash  0x000000-0x06A000  SDM firmware (copies at 0x080000, 0x100000, 0x180000)
#          0x200000-...       the rest of the design's .hps.rbf (from its offset 0x6A000): descriptor (with the HPS IO
#                             hash), periphery / HPS IO configuration, descriptor copy, then the HPS FSBL (U-Boot SPL)
#   .hps.rbf (same content, plain byte order): 0x000000 firmware | 0x06A000 descriptor | 0x06C000 periphery
#          | 0x0AD000 descriptor copy | 0x0B0000.. FSBL (exact start depends on the SPL's size)
# A .hps.rbf is compared as it is; a .jic is first turned back into its .hps.rbf view (firmware + 0x200000 region).
import sys
REV = bytes(int('{:08b}'.format(b)[::-1], 2) for b in range(256))
MARK = bytes.fromhex('2c2c000300000000')

def load(path):
    d = open(path, 'rb').read()
    if d[:3] == b'JIC':
        fl = d[0xA4:0xA4 + 0x1000000].translate(REV)
        copies = [fl[o:o + 0x6A000] for o in (0, 0x80000, 0x100000, 0x180000)]
        same = all(c == copies[0] for c in copies)
        rest = fl[0x200000:0x200000 + 0x100000].rstrip(b'\xff')
        return d, copies[0] + rest, same
    return d, d, True

def hpsio(view):
    i = view.find(MARK)
    return view[i + 8:i + 40].hex().upper() if i >= 0 else None

def runs(a, b, lo, hi):
    n = 0; out = []; i = lo
    while i < hi:
        if a[i] != b[i]:
            j = i
            while j < hi and a[j] != b[j]: j += 1
            out.append((i, j)); n += j - i; i = j
        else:
            i += 1
    return n, out

(ra, a, sa), (rb, b, sb) = load(sys.argv[1]), load(sys.argv[2])
import re
for tag, r in (('A', ra), ('B', rb)):
    if r[:3] == b'JIC':
        strs = [x.decode() for x in re.findall(rb'[ -~]{6,}', r[:0xA4])]
        print(tag, 'jic header:', ' | '.join(strs))
print('firmware copies identical: A', sa, ' B', sb)
print('HPS IO hash A', hpsio(a)); print('HPS IO hash B', hpsio(b))
L = min(len(a), len(b))
for name, lo, hi in (('SDM firmware', 0, 0x6A000), ('descriptor', 0x6A000, 0x6C000), ('periphery / HPS IO', 0x6C000, 0xAD000),
                     ('descriptor copy', 0xAD000, 0xB0000), ('FSBL (SPL) + tail', 0xB0000, L)):
    n, rr = runs(a, b, lo, min(hi, L))
    print(f'{name:22s} {lo:06x}-{min(hi, L):06x}: ' + ('IDENTICAL' if n == 0 else f'{n} bytes differ in {len(rr)} runs: ' + ' '.join(f'{x:x}+{y-x}' for x, y in rr[:8])))
print('lengths', len(a), len(b), 'whole view identical:', a == b)
