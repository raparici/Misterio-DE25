# Building a core for Misterio-DE25

A Misterio core is a MiSTer core (an `emu` module talking to Main through `hps_io`) wrapped in the DE25-Nano top and
built with Quartus Prime Pro for the Agilex 5. This page lists what a core must match so that it loads on a board
running this platform's QSPI image, and what the platform expects from it.

## 1. The tool, exactly

- **Quartus Prime Pro 26.1.1 Build 130**, no patch. The free licence for the Agilex 5 E-series is enough.
- Device **`A5EB013BB23BE4SCS`** (the DE25-Nano), `HPS_INITIALIZATION "HPS FIRST"`.

The Quartus version is one of the inputs of the HPS IO hash (§3): the same design compiled with another version
(25.3.1 or 26.3.0, for example) gets another hash and will not load on this platform's QSPI image.

## 2. The files

| from this repository | what it gives the core |
|---|---|
| `framework/constraints/de25_nano_board.qsf` | the device, the HPS-first settings, every pin location and I/O standard of the board. `source` it from the core's `.qsf` |
| `framework/constraints/ghrd_timing.sdc` | Intel's sample SDC for the HPS clocks |
| `framework/sys/` | the MiSTer `sys/` modules (OSD, scaler, video mixer, audio, `hps_io`, ...). Upstream text plus the changes Quartus Prime Pro needs: no initialised block-local registers (Warning 16754: Quartus Pro folds them to constants) and no net used before its declaration (Warnings 16746 / 16788: the driver is dropped) |
| `framework/de25/de25_lw_regs.sv` | the register window on the HPS lightweight bridge: the mailbox (`gp_out` / `gp_in` of upstream's `sys_top.v`), the scaler configuration Main reads, the UART, the audio descriptor. The map is in the file's header |
| `framework/de25/de25_adv7513_init.v` | the ADV7513 HDMI transmitter set-up. On this board the HPS cannot reach the chip's I2C bus, so the fabric programs it |
| `framework/de25/debounce.sv` | Altera's debounce (MIT-0) for the board's keys |
| `framework/de25/hps/*.tcl` | Platform Designer scripts that build the core's HPS system (§4) |
| `framework/de25/de25_fb_bridge.v` | the scaler's frame-buffer port inside the HPS system |
| `framework/de25/ip/de25_plls.tcl` | the IOPLLs as `altera_iopll` variants (BigMig's five; keep the system and HDMI ones) |
| `framework/de25/build_id.tcl` | the build-date stamp (`BUILD_DATE`), as MiSTer's `sys/build_id.tcl` |

The top is the core's own today: BigMig-DE25Nano's `golden_top.v` is the reference (a generic `de25_top.v` with
Sorgelig's `sys_top.v` structure is planned for this directory).

## 3. The HPS IO hash: the rule that decides whether a core boots

On Agilex 5 the board first boots a Phase-1 image from QSPI (the HPS boot loader and the HPS I/O configuration), and
Linux later loads a core's `.core.rbf`. The device's secure manager accepts a core only if its **HPS IO hash** equals
the Phase-1 image's; any other core stops the board until a power cycle.

This platform's hash is **`D921CDF7CADFEECA11572B24600BFD337FFD119E47601CA5075AA911EEC3D07A`**.

What keeps a core in that group (measured on three independently written designs, Terasic's GHRD, Altera's baseline
and BigMig, which all land on D921CDF7 with 26.1.1):

1. Quartus Prime Pro **26.1.1 Build 130**.
2. The **same HPS system**: the Agilex 5 HPS and the `emif_io96b_hps` LPDDR4 interface with the board's parameters (§4).
3. The board's **HPS EMIF and HPS I/O pin locations and I/O standards**, unchanged (`de25_nano_board.qsf`).
4. **Nothing else of the core in I/O bank 3A** (the HPS memory bank): no user pins there, and **no PLL placed in
   `IOPLL_X63_Y53_*`**. Pin a core PLL elsewhere, e.g.
   `set_instance_assignment -name PLL_LOCATION IOPLL_X106_Y53_N346 -to <instance>` (a PLL the fitter puts in an HPS
   I/O bank moves the hash).
5. The core split into its two halves with `quartus_pfg ... -o hps=ON`; the board loads the `.core.rbf`.

The top, the `sys` shell and everything else of the core are free: they do not enter the hash.

Check every build before it goes near a board:

```sh
boot/qspi/hpsio-hash.py output_files/<revision>.core.hps.rbf    # must print D921CDF7CADFEECA...EEC3D07A
```

(`quartus_pfg -i <file>` prints the same hash.)

## 4. The HPS system

Two ways to make it, both measured to give D921CDF7:

- **From Altera's MIT-licensed DE25-Nano baseline** (`altera-fpga/agilex5-ed-hps-baseline`, tag
  `QPDS26.1.1_REL_GSRD_PR`): run `framework/de25/hps/de25_hps_subsys_altera.tcl` over its `hps_subsys.qsys`, then
  `de25_hps_system_altera.tcl` (header of each script). Nothing of Terasic's is needed.
- **From Terasic's GHRD** (the user's own copy of the DE25-Nano System CD): `framework/de25/hps/de25_hps_system.tcl`
  removes the demonstration instances and adds the core's bridges.

The order of a full build (BigMig-DE25Nano's README has the commands): the two HPS system scripts, `de25_plls.tcl`,
`qsys-generate`, the F2SDRAM read-acceptance patch, `build_id.tcl`, then the compile.

Either way the system exports the LW bridge (for `de25_lw_regs.sv`), the HPS-to-FPGA bridge, the FPGA-to-HPS port, and
an Avalon port into the HPS SDRAM for the scaler's frame buffer.

## 5. What the platform expects from a core at run time

- The LW window of `de25_lw_regs.sv` at `0x2000_0000`: the system ID `0xACD5CAFE` at `+0x1_0000` and the core magic
  `0x5CA623xx` at `+0x1_0100 + 0x1C` (the boot service checks both before Main starts), the scaler configuration block
  at `+0x1_0200` (Main writes the frame-buffer base there).
- The `emu` / `hps_io` contract of upstream MiSTer, unchanged: a MiSTer core's RTL is meant to recompile as it is.
- Answer every access on the LW bridge: an error response there is an SError on the HPS (a kernel panic).

## 6. Loading a core

Put the `.core.rbf` in `/media/fat/cores/<Name>.rbf` (and a 0-byte `/media/fat/<Name>.rbf` for Main's core list).
`/etc/de25-default-core` names the core the board starts with. To try a new core, write its name to
`/etc/de25-next-core` and reboot: the next boot loads it once (the request is removed before the load), and the boot
after that is the default core again, so a core that hangs the board costs one power cycle. Prefer this to loading a
core into a running one from a shell.
