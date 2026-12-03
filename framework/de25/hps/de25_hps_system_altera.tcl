# de25_hps_system_altera.tcl -- the BigMig core's Platform Designer system, built from Altera's MIT-licensed DE25-Nano
# baseline (altera-fpga/agilex5-ed-hps-baseline, tag QPDS26.1.1_REL_GSRD_PR, the DE25-Nano "baseline-a55" design).
#
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
#
# WHY. de25_hps_system.tcl derives the system from Terasic's GHRD qsys_top.qsys, a file the user must bring (Terasic's
# terms forbid duplicating it). Altera publishes the same board's HPS system under the MIT licence: hps_subsys.qsys with
# ip/hps_subsys/agilex_hps.ip and emif_io96b_hps.ip, the f2sdram adapter (custom_ip/f2sdram_adapter_hw.tcl,
# ip/fabric_subsys/f2sdram_adapter.ip). This script
# builds BigMig's top-level system from those and our own bridges; nothing of Terasic's is read.
#
# THE SYSTEM (the same exports, with the same names, as de25_hps_system.tcl's, so golden_top.v is unchanged):
#   subsys_hps         Altera's hps_subsys.qsys (u_agilex_hps + u_emif_hps) with Altera's f2sdram adapter added by
#                      de25_hps_subsys_altera.tcl (run that first)
#   fb_bridge          an Avalon-MM pipeline bridge, 128-bit, 32-bit byte address, bursts of 16, 4 reads in flight:
#                      ascal's way into the f2sdram port (exported as fb_ram)
#   clk_100 / rst_in   a clock bridge (100 MHz) and an active-low reset bridge: the top's system_clk_100_internal and
#                      system_reset_n; they clock and reset the lwh2f, h2f and f2sdram ports
#   user_rst_clkgate_0 the user-reset clock gate (intel_user_rst_clkgate 1.0.1, ninit_done)
#   exports            lwh2f, h2f, f2h_axi (fpga2hps) with its own f2h_clk / f2h_rst, f2h_irq1_in, h2f_reset,
#                      h2f_warm_reset_handshake, hps_io, the EMIF's five, clk_100, reset, ninit_done, fb_ram
# Differences from the Terasic-derived system: none in the address widths -- de25_hps_subsys_altera.tcl sets the
# fpga2hps / f2sdram widths to 32 bits (Altera's baseline has 38 / 40), so the top's nets match. The HPS IO settings
# (pin multiplexing, IO delays) come from the board's QSPI image, not from a core.rbf.
#
# HOW: in a mirror holding Altera's baseline files (never in the build tree; Quartus Prime Pro 26.1.1):
#     qsys-script --script=de25_hps_subsys_altera.tcl --quartus-project=<a project pinning A5EB013BB23BE4SCS>
#     qsys-script --script=de25_hps_system_altera.tcl --quartus-project=<the same>
#     qsys-generate qsys_top_min_bigmig.qsys --synthesis=VERILOG ...
#   then apply qsys_patches/f2sdram_read_acceptance.sh to the generated interconnect.
package require -exact qsys 18.1
set_validation_property AUTOMATIC_VALIDATION false

create_system qsys_top_min_bigmig
set_project_property DEVICE_FAMILY {Agilex 5}
set_project_property DEVICE A5EB013BB23BE4SCS

add_instance subsys_hps hps_subsys

add_component clk_100 ip/qsys_top/clk_100.ip altera_clock_bridge clk_100
load_component clk_100
set_component_parameter_value EXPLICIT_CLOCK_RATE 100000000
set_component_parameter_value NUM_CLOCK_OUTPUTS 1
save_component
add_component rst_in ip/qsys_top/rst_in.ip altera_reset_bridge rst_in
load_component rst_in
set_component_parameter_value ACTIVE_LOW_RESET 1
set_component_parameter_value SYNCHRONOUS_EDGES none
set_component_parameter_value NUM_RESET_OUTPUTS 1
set_component_parameter_value USE_RESET_REQUEST 0
set_component_parameter_value SYNC_RESET 0
save_component
add_component user_rst_clkgate_0 ip/qsys_top/user_rst_clkgate_0.ip intel_user_rst_clkgate user_rst_clkgate_0 1.0.1
load_component user_rst_clkgate_0
set_component_parameter_value outputType {Conduit Interface}
save_component

# fb_bridge, as in de25_hps_system.tcl
add_component fb_bridge ip/qsys_top/qsys_top_fb_bridge.ip altera_avalon_mm_bridge fb_bridge 20.1.0
load_component fb_bridge
set_component_parameter_value DATA_WIDTH 128
set_component_parameter_value SYMBOL_WIDTH 8
set_component_parameter_value ADDRESS_WIDTH 32
set_component_parameter_value USE_AUTO_ADDRESS_WIDTH 0
set_component_parameter_value ADDRESS_UNITS SYMBOLS
set_component_parameter_value MAX_BURST_SIZE 16
set_component_parameter_value MAX_PENDING_RESPONSES 4
set_component_parameter_value MAX_PENDING_WRITES 0
set_component_parameter_value LINEWRAPBURSTS 0
set_component_parameter_value PIPELINE_COMMAND 1
set_component_parameter_value PIPELINE_RESPONSE 1
set_component_parameter_value USE_RESPONSE 0
set_component_parameter_value USE_WRITERESPONSE 0
set_component_parameter_value SYNC_RESET 0
set_component_parameter_value S0_WAITREQUEST_ALLOWANCE 0
set_component_parameter_value M0_WAITREQUEST_ALLOWANCE 0
save_component

# clocks and resets (fpga2hps has its own, exported)
foreach c {subsys_hps.lwhps2fpga_clk subsys_hps.hps2fpga_clk subsys_hps.f2sdram_clk subsys_hps.f2sdram_adapter_clk fb_bridge.clk} {
    add_connection clk_100.out_clk $c
}
foreach r {subsys_hps.lwhps2fpga_rst subsys_hps.hps2fpga_rst subsys_hps.f2sdram_rst subsys_hps.f2sdram_adapter_rst fb_bridge.reset} {
    add_connection rst_in.out_reset $r
}

# the framebuffer path: fb_bridge -> the adapter (inside subsys_hps) -> the HPS f2sdram port; the interconnect settings
# are those of BigMig's Terasic-derived system (de25_hps_system.tcl copies them from the GHRD's own f2sdram connection)
set c fb_bridge.m0/subsys_hps.f2sdram_adapter_axi4_sub
add_connection fb_bridge.m0 subsys_hps.f2sdram_adapter_axi4_sub
foreach {p v} {
    baseAddress 0x0000 arbitrationPriority 1
    qsys_mm.burstAdapterImplementation PER_BURST_TYPE_CONVERTER qsys_mm.clockCrossingAdapter AUTO
    qsys_mm.fifoDepth 8 qsys_mm.maxAdditionalLatency 4 qsys_mm.syncResets TRUE
    qsys_mm.widthAdapterImplementation GENERIC_CONVERTER qsys_mm.interconnectType STANDARD
    qsys_mm.piplineType PIPELINE_STAGE qsys_mm.responseFifoType REGISTER_BASED
} { set_connection_parameter_value $c $p $v }

# exports
add_interface clk_100 clock sink
set_interface_property clk_100 EXPORT_OF clk_100.in_clk
add_interface reset reset sink
set_interface_property reset EXPORT_OF rst_in.in_reset
add_interface ninit_done conduit end
set_interface_property ninit_done EXPORT_OF user_rst_clkgate_0.ninit_done
add_interface fb_ram avalon slave
set_interface_property fb_ram EXPORT_OF fb_bridge.s0
add_interface lwh2f axi4 start
set_interface_property lwh2f EXPORT_OF subsys_hps.lwhps2fpga
add_interface h2f axi4 start
set_interface_property h2f EXPORT_OF subsys_hps.hps2fpga
add_interface f2h_axi ace5lite end
set_interface_property f2h_axi EXPORT_OF subsys_hps.fpga2hps
add_interface f2h_clk clock sink
set_interface_property f2h_clk EXPORT_OF subsys_hps.fpga2hps_clk
add_interface f2h_rst reset sink
set_interface_property f2h_rst EXPORT_OF subsys_hps.fpga2hps_rst
add_interface f2h_irq1_in interrupt start
set_interface_property f2h_irq1_in EXPORT_OF subsys_hps.f2h_irq1_in
add_interface h2f_reset reset source
set_interface_property h2f_reset EXPORT_OF subsys_hps.h2f_reset
add_interface h2f_warm_reset_handshake conduit end
set_interface_property h2f_warm_reset_handshake EXPORT_OF subsys_hps.h2f_warm_reset_handshake
add_interface hps_io conduit end
set_interface_property hps_io EXPORT_OF subsys_hps.hps_io
foreach e {emif_hps_emif_mem_0 emif_hps_emif_mem_ck_0 emif_hps_emif_mem_reset_n emif_hps_emif_oct_0} {
    add_interface $e conduit end
    set_interface_property $e EXPORT_OF subsys_hps.$e
}
add_interface emif_hps_emif_ref_clk_0 clock sink
set_interface_property emif_hps_emif_ref_clk_0 EXPORT_OF subsys_hps.emif_hps_emif_ref_clk_0

save_system qsys_top_min_bigmig.qsys
puts "DE25-HPS-SYSTEM-ALTERA-OK"
