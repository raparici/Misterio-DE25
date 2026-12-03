# The QSPI image

The DE25-Nano boots **HPS first**: at power-on the device loads a Phase-1 image from its QSPI flash (the HPS boot
loader, U-Boot SPL, and the HPS I/O configuration), the HPS boots Linux from the SD card, and Linux then loads the core
into the fabric. The QSPI image holds no core. It is flashed **once**, over JTAG; nothing on the board ever writes it
(`bigmig_update.sh` never does).

## The HPS IO hash

Every Phase-1 image and every core carries an HPS IO hash. The device loads a core only if its hash equals the
flashed image's; any other core stops the board until a power cycle. This platform's group is
`D921CDF7CADFEECA11572B24600BFD337FFD119E47601CA5075AA911EEC3D07A`: the release's image, every core of this platform,
and any core built as `docs/BUILD-A-CORE.md` says. `hpsio-hash.py <file>` prints the hash of a `.rbf` or `.jic`.

## Flashing it (once)

The short version is step 1 of the README's *Install for Dummies*. From a Linux or Windows PC with the Quartus Prime
Programmer (Pro 26.1.1), the board's USB-C cable connected:

```sh
bash bigmig-de25nano-qspi.sh Misterio-DE25-qspi-<date>.jic      # both are assets of the release
```

`--dry-run` stops before the flash; `--yes-flash <the image's sha256>` asks nothing (for a script or an operator: it
flashes only that exact image). It checks the image's sha256, finds exactly one DE25-Nano on the JTAG cables, says how
to set the switch, asks, and
runs `quartus_pgm -c <the DE25-Nano cable> -m jtag -o "pvi;<image>"` (program and verify). By hand, that is the
command. With the board off, set the configuration switch SW5 to JTAG (SW5.1, SW5.2 and SW5.3 OFF; Terasic's manual writes OFF as "1"), power on, flash,
power off, and **put SW5 back to AS Fast (QSPI): SW5.1 OFF, SW5.2 ON, SW5.3 ON**. A board left in JTAG mode looks dead: the SD
card, Ethernet and the console all leave the HPS through FPGA pins. JTAG works whatever the QSPI holds, so a bad flash
is always recoverable by flashing again; Terasic's factory image is `golden_top_hps.jic` in the board's System CD.

On Linux the Programmer needs access to the board's USB Blaster III (USB `09fb:6026`), for example
`/etc/udev/rules.d/51-usbblaster.rules`:
`SUBSYSTEM=="usb", ATTR{idVendor}=="09fb", ATTR{idProduct}=="6026", MODE="0666"`, then replug the cable.

## Building it

```sh
./build-spl.sh --out <dir>                                    # U-Boot SPL from Terasic's public tag (Docker)
./build-qspi-jic.sh <design.sof> <dir>/build/spl/u-boot-spl-dtb.hex <out dir>   # quartus_pfg, two steps
```

`build-spl.sh --terasic-clock` reproduces the SPL in Terasic's DE25-Nano package byte for byte (sha256
`096f53ea…f72f823`): the proof that it comes from that public source. `build-qspi-jic.sh` refuses any result whose
HPS IO hash is not D921CDF7. The `.sof` is any HPS-first design of the group: the release uses the compile of the core
it names; Altera's MIT DE25-Nano baseline (`baseline_a55.sof`) gives the same hash.

## The fine print

The release's QSPI image is built with Altera Quartus Prime Pro 26.1.1 from the FPGA design of the BigMig-DE25Nano
core (the same compile as that release's `BigMig.rbf`): our GPL-3.0 core, whose HPS system is built from Altera's
MIT-licensed DE25-Nano baseline design (`altera-fpga/agilex5-ed-hps-baseline`, tag `QPDS26.1.1_REL_GSRD_PR`) with the
board's two HPS I/O delay settings, and the U-Boot SPL of Terasic's public `u-boot-socfpga` tag `de25_nano_revA_v1.0`
(commit `d0f8813fd6bf`), rebuilt by us byte-identical to the SPL in Terasic's DE25-Nano package. No Terasic design file
is in it. Its HPS IO hash is `D921CDF7CADFEECA…EEC3D07A`; every core of this platform, and any core compiled with
Quartus Prime Pro 26.1.1 for the same HPS configuration, carries the same hash. A core with another hash will stop the
board when loaded (power cycle to recover).

*Licences.* The SPL is U-Boot, GPL-2.0-or-later: its complete source is attached to the release
(`u-boot-socfpga-d0f8813f-src.tar.xz`, with `build-spl.sh`). The configuration data, including the device firmware
that Quartus embeds in every Agilex 5 programming file, is output of Altera's tools and IP: *"your use is for the sole
purpose of programming logic devices manufactured by Altera and sold by Altera or its authorized distributors."* Use it
only to program the Agilex 5 of a Terasic DE25-Nano. Altera and Quartus are trademarks of Altera Corporation; Terasic
and DE25-Nano are trademarks of Terasic Inc. This image is not made, endorsed or supported by Altera or Terasic.

*Credits.* Terasic, for the DE25-Nano, its reference design and its public U-Boot, TF-A and Linux trees, from which
this platform was first brought up; Altera, for Quartus, the Agilex 5 HPS and the DE25-Nano baseline design.
