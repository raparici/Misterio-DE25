# The boot chain

| stage | where it comes from | what Misterio changes |
|---|---|---|
| SDM firmware + HPS I/O configuration + U-Boot SPL | the QSPI image, flashed once (`qspi/`) | nothing in the SPL: Terasic's public tag, rebuilt byte-identical |
| BL31 (Arm Trusted Firmware) | inside the SD card's `u-boot.itb` | Terasic's TF-A tag + `atf/patches/`: five Altera fixes from upstream TF-A, and ours — the HPS clocks this part is rated for, a retried FPGA reconfiguration, a mailbox bounds fix, and a SiP call that sets the Cortex-A76 clock at run time (Main's Host Speed) |
| U-Boot proper | inside the SD card's `u-boot.itb` | nothing: the board's own `u-boot.itb` is kept, and only its BL31 is replaced |
| `boot.scr.uimg` | the SD card's FAT partition | our own script (`boot.cmd`, `boot.its`), written from U-Boot's documentation: it loads a kernel and its device tree and runs `booti`: `Image` + `socfpga_agilex5_de25_nano.dtb`, or the pair `kernel-default.txt` (from now on) or `kernel-once.txt` (one boot) names (`../linux/README.md`); no `bridge enable` (the bridges are opened once Linux has configured the core) |
| Linux, its device tree, modules | the FAT partition and the root file system | `../linux/` |

Build:

```sh
./build-bl31.sh --out <dir>                 # BL31 (Docker; amd64 container, Terasic's compiler)
mkimage -f boot.its boot.scr.uimg           # the boot script (u-boot-tools)
```

`bigmig_update.sh` splices the release's `bl31.bin` into the board's `u-boot.itb` and accepts the result only if it is
the expected file, byte for byte; the original stays on the FAT partition as `u-boot.itb.terasic`.

`vendor.lock` names every vendor source by URL, tag and commit.

**Lineage, for the record.** The board's stock script (Terasic's `boot.scr.uimg`) is a modified copy of Altera's
`agilex5_uboot.txt` in the Yocto layer [meta-intel-fpga-refdes](https://github.com/altera-opensource/meta-intel-fpga-refdes)
(`recipes-bsp/u-boot/files/`, MIT, Copyright Altera Corporation; Teoh Ji Sheng and others). Misterio-DE25's script is
written anew and shares only the U-Boot commands every such script uses.
