# The Linux kernel kit

The board runs Linux **6.18.37** from Altera's tree (`altera-fpga/linux-socfpga`, branch `socfpga-6.18.37-lts`), which
has the device tree for this board, the configfs overlay interface and the vendor service-layer driver the FPGA manager
needs. On it:

| patch | what | from |
|---|---|---|
| `0001` | MiSTer's input and HID changes, all of them (mouse grab per client, key and pad mappings, `xpad.cpoll`, the extra pad drivers) | `MiSTer-devel/Linux-Kernel_MiSTer` `MiSTer-v6.18`, verbatim |
| `0002` | `mousedev` includes `linux/compat.h` (arm64 builds its compat ioctl) | ours |
| `0003` | `MiSTer_fb`, the frame buffer Main draws its menu into | `Linux-Kernel_MiSTer` `MiSTer-v6.18`, verbatim |
| `0004`, `0005` | `MiSTer_fb` on arm64 (no `NO_IRQ`, the IRQ freed, a write-combined mapping) | ours |
| `0006` | the device tree on Altera's DE25-Nano file: the reserved memory for the scaler's frame buffer and the Amiga's fast RAM, the `MiSTer_fb` node, the SD clock capped at 25 MHz, the SD 1.8 V regulator and the QSPI controller left off, all five watchdogs on | ours |

`bm25_de25_nano_defconfig` is the whole configuration. `vendor.lock` pins the Altera commit and the
`Linux-Kernel_MiSTer` commit the MiSTer pieces come from.

Build (Docker, a native arm64 host — Apple silicon or arm64 Linux):

```sh
./build.sh <out dir> [<a local clone of altera-fpga/linux-socfpga>]
./build-kmods.sh <Main's de25/kmod directory> <out dir>
```

`build.sh` writes `Image`, `socfpga_agilex5_de25_nano.dtb`, `modules-6.18.37.tar.gz`, `Module.symvers`, `config`,
`BUILDINFO` and `SHA256SUMS`. The sources go into a named Docker volume (`KVOL`, default `de25-kernel-618`): on macOS a
bind mount would fold the tree's case-colliding file names. The kernel release is `6.18.37`; `build-kmods.sh` builds the
platform's two out-of-tree modules (`bigmig_amp.ko`, `mister_audio_de25.ko`, sources in Main's `de25/kmod/`) against
the tree `build.sh` left in that volume.

## On the SD card: 6.18 by default, 6.12 kept for rollback

The 6.18 kernel lives on the FAT partition beside the one it replaced, under its own names: `Image-6.18.37` and
`socfpga_agilex5_de25_nano-6.18.37.dtb`, with its modules in `/lib/modules/6.18.37`. The boot script (`../boot/boot.cmd`)
starts `Image` and `socfpga_agilex5_de25_nano.dtb` unless a text file on the FAT partition names another pair:

- `kernel-default.txt` (`bm_kernel=<file>` and `bm_fdt=<file>` lines): the kernel the card boots from now on. The
  installer writes it for 6.18.
- `kernel-once.txt` (same format): a pair to boot ONE time. The script deletes the file before it starts that kernel
  and adds `panic=10`, so any reset after it boots the default again.
- A pair that does not load falls back to `Image` + `socfpga_agilex5_de25_nano.dtb`.

`/proc/cmdline` ends with `bm25.kernel=<file>`: the kernel the script started.

**Rollback to 6.12:** delete `kernel-default.txt` on the FAT partition (from a computer's card reader, or from Linux)
and reboot: the card boots `Image`, the kernel that was there before (6.12.11). The next install of a release writes
the file again.

## Linux 6.12.11 (the previous kernel, kept for rollback)

`6.12/` is the kit of the kernel the board ran before: Terasic's Agilex 5 tree (`terasic/linux-socfpga`, tag
`de25_nano_revA_v1.0`), with:

| patch | what | from |
|---|---|---|
| `0001` | MiSTer's input changes (mouse grab per client, MiSTer key and pad mappings, `xpad.cpoll`) | `MiSTer-devel/Linux-Kernel_MiSTer`, ported to 6.12 |
| `0002` | `MiSTer_fb`, the frame buffer Main draws its menu into | `Linux-Kernel_MiSTer`, verbatim |
| `0003` | the device tree: the reserved memory for the scaler's frame buffer and the Amiga's fast RAM, the `MiSTer_fb` node, the SD clock capped at 25 MHz | ours |
| `0004`–`0006` | `MiSTer_fb` on arm64 (no `NO_IRQ`, the IRQ freed, a write-combined mapping) and one include 6.12 needs | ours |

`config-fragment` holds the options on top of Terasic's `de25-nano.config`. `6.12/build.sh <out dir> [<a local clone
of terasic/linux-socfpga>]` writes the same files as the 6.18 kit, with `modules-6.12.11.tar.gz`, through the Docker
volume `de25-kernel-nk`.
