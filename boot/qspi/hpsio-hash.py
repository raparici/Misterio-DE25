#!/usr/bin/env python3
# hpsio-hash.py <file>... -- print the HPS IO hash stored in an Agilex 5 .rbf / .jic (no Quartus needed).
# The 32-byte hash follows the marker 2c 2c 00 03 00 00 00 00 in the section after the SDM firmware (offset ~0x6A3xx);
# a .jic stores its flash data bit-reversed per byte, so it is searched both ways. Ruben Aparicio (@raparici).
# Checked against quartus_pfg -i.
import sys
MARK = bytes.fromhex('2c2c000300000000')
REV = bytes(int('{:08b}'.format(b)[::-1], 2) for b in range(256))
for f in sys.argv[1:]:
    d = open(f, 'rb').read()
    found = []
    for name, buf in (('raw', d), ('bitrev', d.translate(REV))):
        i = buf.find(MARK)
        while i >= 0:
            h = buf[i + 8:i + 40]
            if any(h):
                found.append((name, hex(i), h.hex().upper()))
            i = buf.find(MARK, i + 1)
    hs = sorted(set(x[2] for x in found))
    print(f'{f.split("/")[-1]}: ' + (', '.join(hs) if hs else 'NO HASH FOUND') + f'  ({len(found)} copies)')
