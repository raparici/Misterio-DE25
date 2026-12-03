# de25_hps_subsys_altera.tcl -- the BigMig core's HPS subsystem, built from Altera's MIT-licensed DE25-Nano baseline
# (github.com/altera-fpga/agilex5-ed-hps-baseline, tag QPDS26.1.1_REL_GSRD_PR: hps_subsys.qsys,
# ip/hps_subsys/agilex_hps.ip, ip/hps_subsys/emif_io96b_hps.ip, ip/fabric_subsys/f2sdram_adapter.ip and
# custom_ip/f2sdram_adapter_hw.tcl; MIT, Copyright (C) 2025 Altera Corporation).
#
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
#
# Altera's hps_subsys.qsys holds the HPS (u_agilex_hps) and its EMIF (u_emif_hps) and exports the HPS f2sdram AXI port
# as is; Altera's baseline puts the f2sdram adapter in another subsystem. BigMig's top-level system expects the adapter
# INSIDE the HPS subsystem, its slave exported as f2sdram_adapter_axi4_sub with its own clock and reset (that is the
# layout de25_hps_system.tcl inherits), so this script, run over Altera's hps_subsys.qsys:
#   1. adds Altera's f2sdram adapter (ip/hps_subsys/f2sdram_adapter.ip = Altera's ip/fabric_subsys/f2sdram_adapter.ip)
#      and connects its master to u_agilex_hps.f2sdram, with a handshake clock crossing, as BigMig's system has it;
#   2. replaces the f2sdram export by the adapter's slave, clock and reset (f2sdram_clk / f2sdram_rst stay exported);
#   3. sets the HPS's FPGA-to-HPS and FPGA-to-SDRAM address widths to 32 bits, and the adapter's to match: Altera's
#      baseline has 38 / 40, BigMig's masters (fb_bridge, the GPU, the chip mirror) address 32 bits, and Platform
#      Designer refuses a slave wider than its master ("outside the master's address range"). 32 is what the
#      Terasic-derived system has;
#   4. sets two HPS IO delays, IO_INPUT_DELAY14 and IO_OUTPUT_DELAY12, to 21, the values the DE25-Nano board runs
#      (its QSPI image); Altera's baseline has 15. A board parameter: with 15 the FSBL section of a .jic built from
#      this core differs from the board's.
# Nothing else in the HPS or EMIF IP is changed.
package require -exact qsys 18.1
set_validation_property AUTOMATIC_VALIDATION false

load_system hps_subsys.qsys

load_component u_agilex_hps
set_component_parameter_value f2s_address_width 32
set_component_parameter_value f2sdram_address_width 32
set_component_parameter_value IO_INPUT_DELAY14 21
set_component_parameter_value IO_OUTPUT_DELAY12 21
save_component

add_component f2sdram_adapter ip/hps_subsys/f2sdram_adapter.ip
load_component f2sdram_adapter
set_component_parameter_value ADDRESS_WIDTH 32
save_component
set c f2sdram_adapter.axi4_man/u_agilex_hps.f2sdram
add_connection f2sdram_adapter.axi4_man u_agilex_hps.f2sdram
foreach {p v} {
    baseAddress 0x0000 arbitrationPriority 1
    qsys_mm.burstAdapterImplementation GENERIC_CONVERTER qsys_mm.clockCrossingAdapter HANDSHAKE
    qsys_mm.maxAdditionalLatency 1 qsys_mm.syncResets TRUE qsys_mm.widthAdapterImplementation GENERIC_CONVERTER
    qsys_mm.interconnectType STANDARD qsys_mm.piplineType PIPELINE_STAGE qsys_mm.responseFifoType REGISTER_BASED
} { set_connection_parameter_value $c $p $v }

remove_interface f2sdram
add_interface f2sdram_adapter_axi4_sub axi4 end
set_interface_property f2sdram_adapter_axi4_sub EXPORT_OF f2sdram_adapter.axi4_sub
add_interface f2sdram_adapter_clk clock sink
set_interface_property f2sdram_adapter_clk EXPORT_OF f2sdram_adapter.clock
add_interface f2sdram_adapter_rst reset sink
set_interface_property f2sdram_adapter_rst EXPORT_OF f2sdram_adapter.reset

save_system hps_subsys.qsys
puts "DE25-HPS-SUBSYS-ALTERA-OK"
