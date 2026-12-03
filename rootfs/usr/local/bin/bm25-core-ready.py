#!/usr/bin/env python3
# bm25-core-ready.py [--wait] -- is a MiSTer core loaded in the DE25-Nano's FPGA, and does it answer?
#
# Exit 0 and print one line when it does, exit 1 (with the reason) when it does not. With --wait, poll until it
# does; a reason is printed when it changes and every 30 s.
#
# Why the order matters: on Agilex 5 a read through the lightweight HPS-to-FPGA bridge while the fabric holds no
# design is a fatal SError (the kernel panics; it is not a failed read). The QSPI image configures only the HPS, so
# until Linux loads a core the fabric is empty. The fpga_manager's state is therefore checked first, and the
# registers are read only when it is "operating".
#
# The two registers, both in the core's lightweight-bridge window (0x20000000):
#   0x20010000  the system ID, 0xACD5CAFE in every DE25 MiSTer core
#   0x2001011C  the core mailbox's magic word, 0x5CA623nn (nn = the core type)
# /dev/mem is a Device mapping here: every access is one aligned 32-bit word (struct.unpack_from); never a slice.
#
# Ruben Aparicio (@raparici). GPL-2.0-or-later.
import mmap
import os
import struct
import sys
import time

FPGA_STATE = "/sys/class/fpga_manager/fpga0/state"
PAGE = 0x20010000
SYSID_OFF, SYSID = 0x000, 0xACD5CAFE
MAGIC_OFF, MAGIC_TOP = 0x11C, 0x5CA623


def check():
    """(ready, text)"""
    try:
        with open(FPGA_STATE) as f:
            state = f.read().strip()
    except OSError as e:
        return False, "no fpga_manager (%s)" % e.strerror
    if state != "operating":
        return False, "fpga0 is '%s': no core in the fabric" % state
    try:
        fd = os.open("/dev/mem", os.O_RDONLY | os.O_SYNC)
        try:
            m = mmap.mmap(fd, mmap.PAGESIZE, mmap.MAP_SHARED, mmap.PROT_READ, offset=PAGE)
        finally:
            os.close(fd)
        sysid = struct.unpack_from("<I", m, SYSID_OFF)[0]
        magic = struct.unpack_from("<I", m, MAGIC_OFF)[0]
        m.close()
    except (OSError, ValueError) as e:
        return False, "cannot read the bridge: %s" % e
    ok = sysid == SYSID and (magic >> 8) == MAGIC_TOP
    return ok, "sysid 0x%08x, core magic 0x%08x: %s" % (sysid, magic, "core answers" if ok else "no core answers")


def main():
    wait = "--wait" in sys.argv[1:]
    last, said = None, 0.0
    while True:
        ok, text = check()
        if ok or not wait:
            print(text, flush=True)
            return 0 if ok else 1
        now = time.monotonic()
        if text != last or now - said >= 30:
            print("waiting: " + text, flush=True)
            last, said = text, now
        time.sleep(2)


if __name__ == "__main__":
    sys.exit(main())
