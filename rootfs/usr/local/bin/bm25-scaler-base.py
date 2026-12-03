#!/usr/bin/env python3
# bm25-scaler-base.py [base] -- tell the loaded core where the scaler's frame memory is (mister-fb.service).
#
# The DE25 cores' video scaler (ascal) reads and writes its frame memory in the HPS DDR, at a base the HPS gives it
# through the "fbcfg" register block of the lightweight bridge. A core keeps its video off until it has been given
# its base (the core compares the value with the one it was built for), and every core load clears the block, so
# this runs after each load: at boot (mister-fb.service, ordered after de25-core-load.service) and after a core
# switch (Main and de25-load-core restart mister-fb.service).
#
#   fbcfg at 0x20010200:  +0x00 the base (read/write)   +0x04 status (read)   +0x1C magic, 0x5CA623FB
#
# Which base: the BigMig core with memory contract 3.0 uses 0x9B800000, the value in
# /etc/de25-bigmig-fb-base; every other core (Minimig, A2600, PET, the menu, an older BigMig core) uses 0x9E000000.
# The loaded core is the name in /tmp/de25-current-core (written by de25-load-core and by Main's core loader).
# For a BigMig core both values are written, its own last, so an older BigMig core that expects 0x9E000000 still
# sees its value go by; the value left in the register is the one Main's screenshot code reads back.
# A base given on the command line is written alone (diagnostics).
#
# Waits for the core to answer first (bm25-core-ready.py): the bridge must never be read with an empty fabric.
# /dev/mem is a Device mapping: one aligned 32-bit access at a time (struct), never a slice.
#
# Ruben Aparicio (@raparici). GPL-2.0-or-later.
import mmap
import os
import struct
import subprocess
import sys

READY = "/usr/local/bin/bm25-core-ready.py"
PAGE = 0x20010000
FBCFG = 0x200             # the block's offset in that page
BASE_OFF, STATUS_OFF, MAGIC_OFF = 0x00, 0x04, 0x1C
FBCFG_MAGIC = 0x5CA623FB
DEFAULT_BASE = 0x9E000000
BIGMIG_BASE_FILE = "/etc/de25-bigmig-fb-base"
CURRENT_CORE_FILE = "/tmp/de25-current-core"


def read_word(path):
    try:
        with open(path) as f:
            return f.read().split()[0]
    except (OSError, IndexError):
        return ""


def bases():
    """The values to write, in order; the last one stays."""
    core = read_word(CURRENT_CORE_FILE).lower()
    if core.startswith("bigmig"):
        try:
            own = int(read_word(BIGMIG_BASE_FILE), 0)
        except ValueError:
            own = DEFAULT_BASE          # no file: a card still on contract 2.0, or an older BigMig core
        if own != DEFAULT_BASE:
            return core, [DEFAULT_BASE, own]
    return core or "unknown", [DEFAULT_BASE]


def main():
    if subprocess.call([sys.executable, READY, "--wait"]) != 0:
        print("no core answers: nothing written")
        return 3
    if len(sys.argv) > 1:
        core, values = "given", [int(sys.argv[1], 0)]
    else:
        core, values = bases()

    fd = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
    try:
        m = mmap.mmap(fd, mmap.PAGESIZE, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=PAGE)
    finally:
        os.close(fd)

    magic = struct.unpack_from("<I", m, FBCFG + MAGIC_OFF)[0]
    if magic != FBCFG_MAGIC:
        print("fbcfg magic 0x%08x, expected 0x%08x: this core has no fbcfg block here; nothing written" % (magic, FBCFG_MAGIC))
        return 4
    for v in values:
        struct.pack_into("<I", m, FBCFG + BASE_OFF, v)
    back = struct.unpack_from("<I", m, FBCFG + BASE_OFF)[0]
    status = struct.unpack_from("<I", m, FBCFG + STATUS_OFF)[0]
    m.close()
    print("core %s: scaler base %s -> read back 0x%08x, status 0x%08x"
          % (core, " then ".join("0x%08x" % v for v in values), back, status))
    if back != values[-1]:
        print("the base did not stick")
        return 5
    return 0


if __name__ == "__main__":
    sys.exit(main())
