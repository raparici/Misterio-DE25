#!/usr/bin/env python3
# bm25-mpfe-qos.py read|scanout|revert -- BOARD SIDE (root): the HPS MPFE NoC QoS generators that arbitrate the
# FPGA-to-SDRAM bridge (tbu2noc: ascal's scan-out reads) against the CPUs (ccu_dmi0/1) in front of the one DDR port.
# Nothing programs them on Agilex 5 (not the SPL, BL31 or Linux), so they run at reset values:
# Regulator mode with a 128-byte saturation, smaller than one 256-byte ascal burst, so the scan-out can drop to
# urgency 0 while the A76's traffic stays at 2. Sources: Agilex 5 HPS register map RC28 (MPFE_CSR group), TRM 814346
# 13.4.4; the SPL opens them to non-secure accesses (MPFE_SCR.noc_csr bit 0, socfpga_agilex5-u-boot.dtsi).
#   read     the three generators (CoreId first: a wrong value = a wrong address, stop)
#   scanout  tbu2noc Priority 0x302 (reads urgency 3, writes 2), then Mode 0 (Fixed): the scan-out goes first
#   revert   tbu2noc back to its reset values: Priority 0x200, Mode 3 (Regulator), Bandwidth 0x724, Saturation 8
# The CPU generators are only ever READ here: a CPU generator in Limiter mode with a small budget stalls the SoC.
# 32-bit aligned struct accesses only (never a slice of the mapping: a Device mapping faults on wide copies). Values are lost on an HPS reset; whether
# a core load resets them is unknown, so re-apply after one. Ruben Aparicio (@raparici).
import mmap, os, struct, sys

PAGE = 0x18001000
GEN = {"ccu_dmi0": (0x280, 0xF3C73004), "ccu_dmi1": (0x300, 0xCD77E204), "tbu2noc": (0x380, 0xB78FFE04)}
REGS = (("Priority", 0x8), ("Mode", 0xC), ("Bandwidth", 0x10), ("Saturation", 0x14), ("ExtControl", 0x18))

cmd = sys.argv[1] if len(sys.argv) > 1 else "read"
if cmd not in ("read", "scanout", "revert"):
    sys.exit("usage: bm25-mpfe-qos.py read|scanout|revert")
f = os.open("/dev/mem", os.O_RDWR | os.O_SYNC)
m = mmap.mmap(f, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ | mmap.PROT_WRITE, offset=PAGE)
rd = lambda o: struct.unpack_from("<I", m, o)[0]
def wr(o, v): struct.pack_into("<I", m, o, v)

def show(tag):
    for name, (base, core) in GEN.items():
        cid = rd(base)
        vals = " ".join("%s=0x%x" % (r, rd(base + o)) for r, o in REGS)
        print("%s %-8s CoreId 0x%08x%s  %s" % (tag, name, cid, "" if cid == core else " (EXPECTED 0x%08x)" % core, vals))

show("before")
if any(rd(b) != c for b, c in GEN.values()):
    sys.exit("a CoreId differs: not the documented generators -- nothing written")
t = GEN["tbu2noc"][0]
if cmd == "scanout":
    wr(t + 0x8, 0x302)          # P1 (read urgency) 3, P0 (write urgency) 2
    wr(t + 0xC, 0x0)            # Fixed: the urgencies above apply to every transaction
elif cmd == "revert":
    wr(t + 0xC, 0x3)            # Regulator (the reset mode) first, then its reset parameters
    wr(t + 0x8, 0x200)
    wr(t + 0x10, 0x724)
    wr(t + 0x14, 0x8)
    wr(t + 0x18, 0x0)
if cmd != "read":
    show("after ")
m.close(); os.close(f)
