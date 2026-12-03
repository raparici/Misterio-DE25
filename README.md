# Misterio-DE25

Misterio-DE25 is a MiSTer-like FPGA platform for the DE25nano board. Misterio leverages Agilex 5 power (fast fabric
and 4 x 64 bit ARM cores) to support complex and performance demanding cores like Big box Amigas, 3D PCs and consoles
like the PS2.

It is the part of the machine that every core shares: Linux on the board's two Cortex-A55 cores, the boot chain, the
QSPI image, the services that load a core and start Main, the installer, and the FPGA template a core is built on. The
two Cortex-A76 cores are left to the cores that need them: BigMig, for one, runs its 68k CPU there, bare-metal.

| repository | what it is |
|---|---|
| **Misterio-DE25** (this one) | the platform: Linux kit, boot chain, QSPI image, services, installer, the core template |
| [Main_MiSTer](https://github.com/raparici/Main_MiSTer) | Main: the menu, the OSD, core loading, input. BigMig's fork of MiSTer's Main, one source for both boards; `TARGET=de25` builds it for this one |
| [BigMig-DE25Nano](https://github.com/raparici/BigMig-DE25Nano) | BigMig, the Big Box Amiga whose 68k CPU is the [Emu68](https://github.com/michalsc/Emu68) JIT on a Cortex-A76 |

The board is the Terasic **DE25-Nano**: an Altera Agilex 5 E-series SoC (`A5EB013BB23BE4SCS`) with two Cortex-A76 and
two Cortex-A55 cores, LPDDR4 for the HPS and for the fabric, and an ADV7513 HDMI transmitter.

> **Misterio tries to behave the way MiSTer does.** The `emu` / `hps_io` contract of a MiSTer core is unchanged, Main
> keeps MiSTer's OSD, `MiSTer.ini` and its `bootcore=`, and the framework changes are written so that they can go back
> upstream. What differs is only what this board makes different. A release boots straight into its core: there is no
> menu core (`menu.rbf`) in it yet.

---

## What is in it

```
framework/      the core template
  sys/          the MiSTer sys/ files a DE25-Nano core is built with (upstream text + the changes Quartus Prime Pro needs)
  de25/         the DE25-Nano layer: the LW register window (mailbox, scaler configuration, UART, audio), the ADV7513
                set-up, Altera's debounce, the scripts that make the HPS system and the PLLs, the build-date stamp
  constraints/  the board's pins and device settings, Intel's sample SDC
linux/          the kernel kit: Altera's Linux 6.18.37 + MiSTer's public kernel pieces + our patches, config, build
  6.12/         the previous kernel's kit (Terasic's Linux 6.12.11), kept for rollback
rootfs/         the services and scripts installed on the board (paths as on the board)
boot/           the TF-A (BL31) patches, our U-Boot boot script, the vendor pins
  qspi/         the QSPI image: the U-Boot SPL from Terasic's public tree, the .jic recipe, the HPS IO hash tools
docs/           BUILD-A-CORE.md: how to build a core that boots on this platform
```

Binaries are not committed, and neither are the install tools: both are the assets of the
[releases](#releases).

| in a release | what it is | licence |
|---|---|---|
| `Image-6.18.37`, `socfpga_agilex5_de25_nano-6.18.37.dtb`, `modules-6.18.37.tar.gz` | Linux 6.18.37, its device tree and its modules | GPL-2.0 (the DTB: GPL-2.0 or MIT) |
| `bigmig_amp.ko`, `mister_audio_de25.ko` | the platform's kernel modules, built for 6.18.37: an A76 handed to a bare-metal program and back; HDMI audio | GPL-2.0 |
| `boot.scr.uimg` | our U-Boot boot script (with the kernel choice, `linux/README.md`) | GPL-3.0-or-later |
| `bl31.bin` | the Arm Trusted Firmware (BL31), with the call that sets the A76 clock at run time; the installer puts it into the SD card's `u-boot.itb` | BSD-3-Clause |
| `misterio-de25-rootfs.tar.gz` | the services that load the core and start Main | GPL-3.0-or-later |
| `MiSTer`, `MiSTer.ini` | Main (from [Main_MiSTer](https://github.com/raparici/Main_MiSTer), built with `TARGET=de25`), and a `MiSTer.ini` for a card that has none | GPL-3.0 |
| `Misterio-DE25-qspi-<date>.jic` | the QSPI image, flashed once over JTAG | see [the fine print](#the-qspi-image-the-fine-print) |
| `bigmig_update.sh` | the installer, updater and repair tool | GPL-3.0-or-later |
| `bigmig-de25nano.sh`, `bigmig-de25nano-qspi.sh` | for a new board, run on your computer: the microSD card (downloaded and checked), and the QSPI image | GPL-3.0-or-later |
| `misterio-de25-base-<date>.img.xz`, `misterio-de25-base-recipe-<date>.tar.gz` | the base SD image `bigmig-de25nano.sh` starts from (a small Linux root filesystem and the boot chain), and the recipe it is built with, with its package list | per package (see the recipe's `packages.tsv`); the recipe GPL-3.0-or-later |
| `stable.json` | the release's manifest: every file's size and sha256, read by the installer and the SD tool | — |

The release also carries the complete source of the binaries that are not built from this repository alone: the
Linux tree (`linux-<version>-misterio-src.tar.xz`), the boot loaders, U-Boot and the Arm Trusted Firmware, with a
script that rebuilds them byte for byte (`misterio-de25-bootchain-<date>-src.tar.xz`), and every package of the base SD
image (`misterio-de25-base-<date>-src.tar`). Main's source is
[Main_MiSTer](https://github.com/raparici/Main_MiSTer) at the commit the release names.

---

## Getting started

### Install for Dummies

The whole install, from a factory-fresh DE25-Nano to a running core, is the
**[Install for Dummies](https://github.com/raparici/BigMig-DE25Nano#install-for-dummies)** of BigMig-DE25Nano's README:
the same two tools of its [release](https://github.com/raparici/BigMig-DE25Nano/releases/latest) set up this platform
and BigMig on it. In short:

* **Keep the board's original fan heatsink fitted, connected and unmodified.** The DE25-Nano ships with it, and the
  platform's Main drives it from the chip's temperature, quiet at idle. If you disconnected or changed it, put the
  original back first. You also need a microSD card of 8 GB at least (**32 GB or more recommended**).

1. **Once per board:** set SW5 to JTAG (SW5.1, SW5.2, SW5.3 all OFF), flash `Misterio-DE25-qspi-20261114.jic` with the
   Quartus Prime Programmer 26.1.1 (`bash bigmig-de25nano-qspi.sh Misterio-DE25-qspi-20261114.jic`, or the
   Programmer's window), and set SW5 back to AS Fast (SW5.1 OFF, SW5.2 ON, SW5.3 ON).
2. **On your computer** (macOS or Linux; Windows: WSL): `bash bigmig-de25nano.sh --device <disk> --kickstart KICK.ROM`,
   with your own Kickstart ROM (we don't provide one). It downloads everything itself, checks it and writes the
   microSD card.
3. **Card in, power on, wait.** The HPS LED shows the stage (fast flicker = installing, do not power off; three
   flashes = failed; steady lit = done); the core starts by itself.

**If something goes wrong:** power-cycle the board, it tries again (up to three times in all);
`bigmig/firstboot.log` on the card's FAT partition says why.

<details>
<summary><b>Advanced: install by hand</b></summary>

`bigmig-de25nano.sh --image <file>` also starts from Terasic's DE25-Nano SD image ("Linux Console" 1.1.0 with Linux
6.12.11, from the DE25-Nano's
[Resources page](https://www.terasic.com.tw/cgi-bin/page/archive.pl?Language=English&No=1384&PartNo=4) for signed-in
members). By hand:

1. **The QSPI image, once.** Flash the release's `.jic` over JTAG (`boot/qspi/README.md`).
2. **The SD card.** Write Terasic's image to it. Its stock login is `terasic` / `123`.
3. **Install.** Copy `bigmig_update.sh` (or a core release's zip) to the board and run `sudo bash bigmig_update.sh`.
   It shows what is on the card and what is missing, asks once, installs the platform and the core of the release it
   came with, and keeps every file it replaces.
4. Reboot.

Run it again to update, or to finish an install that was left half-done. It copies itself to
`/media/fat/Scripts/bigmig_update.sh`, which is what the OSD's **Check Updates** runs. It keeps a copy of
every file it replaces. ⚠ It keeps its name, `bigmig_update.sh`, because Main calls it by that path; it installs
the platform alone just as well.

The installer puts Linux 6.18.37 BESIDE the kernel the card had (on Terasic's card, its 6.12.11 `Image`), and
`kernel-default.txt` on the FAT partition makes the boot script start it (`linux/README.md`).

**If the board does not boot after an install:** put the SD card in a computer and, on its FAT partition, delete
`kernel-default.txt` (the card boots `Image` again); if that is not enough, rename `boot.scr.uimg.prev` (or
`boot.scr.uimg.terasic`) back to `boot.scr.uimg`, and the same for `u-boot.itb`.

</details>

---

## Building a core for Misterio-DE25

A Misterio core is a MiSTer core — an `emu` module talking to Main through `hps_io` — wrapped in the DE25-Nano top and
built with Quartus Prime Pro 26.1.1 for the Agilex 5: `docs/BUILD-A-CORE.md` has the details. ⚠ **A core whose HPS IO
hash is not the platform's, `D921CDF7…EEC3D07A` (`boot/qspi/hpsio-hash.py <file>` prints it), stops the board when it is
loaded**, and only a power cycle brings it back.

The source and the build scripts of every part (`framework/`, `linux/`, `boot/`) are in this repository.
Developers who want to build or collaborate: reach us on [Discord](https://discord.gg/sJe9tj6cN) or in
[GitHub issues](https://github.com/raparici/Misterio-DE25/issues).

---

## Main

Main is in its own repository, [Main_MiSTer](https://github.com/raparici/Main_MiSTer): BigMig's fork of MiSTer's
[Main_MiSTer](https://github.com/MiSTer-devel/Main_MiSTer), one source for the DE10-Nano and the DE25-Nano. `TARGET=de25`
builds it for this board, with the DE25-Nano's arm64 platform layer in its `de25/` directory. Its binary is in every
release here, and the release notes name the commit it was built from.

---

## The QSPI image: the fine print

The release's QSPI image (`Misterio-DE25-qspi-<date>.jic`, flashed once) is built with Altera Quartus Prime Pro 26.1.1
from the FPGA design of the BigMig-DE25Nano core (the same compile as that release's `BigMig.rbf`): our GPL-3.0 core,
whose HPS system is built from Altera's MIT-licensed DE25-Nano baseline design (`altera-fpga/agilex5-ed-hps-baseline`,
tag `QPDS26.1.1_REL_GSRD_PR`) with the DE25-Nano's own two HPS I/O delay settings, and the U-Boot SPL of Terasic's public
`u-boot-socfpga` tag `de25_nano_revA_v1.0` (commit `d0f8813fd6bf`), rebuilt by us byte-identical to the SPL in Terasic's
DE25-Nano package. No Terasic design file is in it, and no core: the image holds the device firmware, the periphery and
HPS I/O configuration and the boot loader. Those three parts are byte-identical to the ones in an HPS-first image built
with the same Quartus version from Terasic's own DE25-Nano reference design.

Its HPS IO hash is `D921CDF7CADFEECA…EEC3D07A`; every core of this platform, and any core compiled with Quartus Prime Pro
26.1.1 for the same HPS configuration, carries the same hash. A core with another hash will stop the board when loaded
(power cycle to recover). Check a file with `boot/qspi/hpsio-hash.py <file.rbf>`.

*Licences.* The SPL is U-Boot, GPL-2.0-or-later: its complete source is attached to the release
(`u-boot-socfpga-d0f8813f-src.tar.xz`, with `boot/qspi/build-spl.sh`). The configuration data, including the device
firmware that Quartus embeds in every Agilex 5 programming file, is output of Altera's tools and IP: *"your use is for
the sole purpose of programming logic devices manufactured by Altera and sold by Altera or its authorized
distributors."* Use it only to program the Agilex 5 of a Terasic DE25-Nano. Altera and Quartus are trademarks of
Altera Corporation; Terasic and DE25-Nano are trademarks of Terasic Inc. This image is not made, endorsed or supported
by Altera or Terasic.

*Build it yourself:* `boot/qspi/README.md`.

---

## Releases

A release is a dated set, tagged `YYYYMMDD`, whose files are the assets of a GitHub release: they are tested together
and installed together. Today the platform's files ship inside the core's release,
[BigMig-DE25Nano's](https://github.com/raparici/BigMig-DE25Nano/releases/latest), so one run of the installer sets
up both. The release's `stable.json` asset names the set, with every file's size and sha256; the installer, the OSD's
**Check Updates** and `bigmig-de25nano.sh` read it from the latest release.

⚠ **Do not mix releases.** The kernel, the boot chain, the services and Main are tested as one set; a file kept from an
older one is the first thing to undo if something behaves strangely.

---

## Community

Questions, test builds and discussion: Discord — https://discord.gg/sJe9tj6cN

---

## Credits

Misterio-DE25 stands on other people's work, and most of what a user sees in it is theirs.

- **MiSTer** — Alexey Melnikov (Sorgelig) and the MiSTer-devel contributors: the `sys/` framework, Main, the MiSTer
  Linux kernel pieces (`MiSTer_fb`, the input changes), the menu, and every idea of how such a platform should behave.
- **Minimig** — Dennis van Weeren and the many who carried it after him, Jakub Bednarski, Tobias Gubener, Sorgelig and
  Rok Krajnc among them: the core this platform was first made to run.
- **Emu68** — Michal Schulz: the JIT that made the cores this platform was built for possible.
- **ZZ9000** — MNT Research, and **PiStorm**: the Amiga hardware and community whose work BigMig follows.
- **Altera** — Quartus, the Agilex 5 HPS, the MIT-licensed DE25-Nano baseline design (the HPS system the template
  is built from, `debounce.sv`), and `linux-socfpga`: the Linux 6.18 LTS tree, with the DE25-Nano's device tree, that
  the platform's kernel is built on.
- **The MiSTer kernel** — Alexey Melnikov (Sorgelig) and the `Linux-Kernel_MiSTer` contributors: the input and HID
  changes and `MiSTer_fb`, taken verbatim from its `MiSTer-v6.18` branch.
- **Terasic** — the DE25-Nano, and its public U-Boot, TF-A and Linux trees, from which this platform was first brought
  up, on which its boot loader is built, and on which its previous kernel (6.12, kept for rollback) was built.
- **Retro25** (worstcasebc, GPL-3.0-or-later) and **MiSTer-DE25-Nano** (ahmadexp, GPL-3.0) — their public DE25-Nano
  ports. Main's arm64 layer drew on both (the core-load and restart shape, Device-memory-safe copies, the 64-bit fixes,
  the aarch64 build and several OSD and menu fixes), and some Quartus Prime Pro fixes in `framework/sys/` follow
  Retro25's public patches; each is credited where it is used.
- **Kasper Olesen** — an early MiSTer port to the DE25-Nano, with a Minimig already partly running on it, which we met
  along the way.
- **BigMig-Emu68A9**, BigMig for the DE10-Nano: the Amiga, the seam and the Main that this platform was first built to
  carry.
- Linux, U-Boot, Arm Trusted Firmware, the distribution whose packages the base SD image is built from (see
  [Licences](#licences)), and their many contributors.

New work in this repository is by Ruben Aparicio (@raparici). If an attribution is wrong or missing, please open an
issue: that is a bug like any other.

## Licences

| part | licence |
|---|---|
| `framework/` (sys/ and ours), `rootfs/`, `boot/*.sh`, `boot/boot.cmd`, `boot/qspi/*`, docs | GPL-3.0 (`LICENSE`), as MiSTer |
| the release's install tools (`bigmig_update.sh`, `bigmig-de25nano.sh`, `bigmig-de25nano-qspi.sh`) and the base image's recipe | GPL-3.0-or-later |
| the release's base SD image | each package under its own licence: Ubuntu 22.04 (arm64) packages from Ubuntu's archive, unmodified, listed with their versions in the recipe's `packages.tsv`, their source in the release's source asset; plus the boot chain and kernel above |
| `framework/de25/debounce.sv`, `framework/constraints/ghrd_timing.sdc` | MIT-0 (Altera / Intel; `LICENSES/MIT-0.txt`) |
| `linux/` (patches, config, kit), the release's kernel and modules | GPL-2.0 (`LICENSES/GPL-2.0.txt`) |
| `boot/atf/patches/` and the release's `bl31.bin` | BSD-3-Clause (TF-A; `LICENSES/BSD-3-Clause.txt`) |
| the release's QSPI image | see [the fine print](#the-qspi-image-the-fine-print) |

Each file's own header, where it has one, takes precedence.
