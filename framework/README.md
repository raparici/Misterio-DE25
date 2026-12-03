# The core template

What a DE25 core is built with besides its own RTL. `../docs/BUILD-A-CORE.md` says how to use it.

| file | origin | what it is |
|---|---|---|
| `sys/*` | MiSTer's `sys/` (Template_MiSTer) | upstream text, with the changes Quartus Prime Pro needs where a file needed one; the DE25 additions `alsa_de25.sv`, `de25_fbram_alsa.sv`, `de25_uart16550.sv` are ours |
| `de25/de25_lw_regs.sv` | ours | the register window on the HPS lightweight bridge (the DE25's replacement for the Cyclone V GPO/GPI registers) |
| `de25/de25_adv7513_init.v` | ours | the HDMI transmitter set-up from the fabric |
| `de25/debounce.sv` | Altera (MIT-0) | key debounce |
| `de25/hps/*.tcl` | ours | the HPS system, from Altera's MIT DE25-Nano baseline or from Terasic's GHRD |
| `constraints/de25_nano_board.qsf` | board facts | device, HPS-first settings, pin locations and I/O standards |
| `constraints/ghrd_timing.sdc` | Intel (MIT-0) | the HPS clocks |

Changes to `sys/` are kept small and written so they can be offered back to MiSTer.
