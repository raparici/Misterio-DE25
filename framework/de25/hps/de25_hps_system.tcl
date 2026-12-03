# de25_hps_system.tcl -- the BigMig core's Platform Designer system, derived from the user's own Terasic GHRD.
#
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
#
# WHAT. Terasic's DE25-Nano GHRD (Demonstration/SoC_FPGA/GHRD, not redistributed here: the user supplies it) has a
# top-level system, qsys_top.qsys, holding the HPS subsystem (subsys_hps = hps_subsys.qsys: the Agilex 5 HPS and its
# EMIF) plus demonstration logic: a peripheral subsystem behind the lightweight bridge (sysid, PIOs), a JTAG debug
# subsystem, an on-chip RAM on the HPS-to-FPGA bridge, an f2sdram master window and an ACE5-Lite translator on the
# FPGA-to-HPS bridge. A MiSTer core needs the HPS and its bridges and nothing else of that, so this script:
#   1. removes the demonstration instances (their connections and exports go with them);
#   2. adds fb_bridge, an Avalon-MM pipeline bridge (128-bit, 32-bit byte address, bursts of 16, 4 reads in flight)
#      whose master drives the HPS f2sdram port: ascal's framebuffer reads and writes (exported as fb_ram);
#   3. exports the three HPS bridges to the top: lwh2f (lwhps2fpga, the register window de25_lw_regs serves),
#      h2f (hps2fpga, the Emu68 chip seam and the GPU registers) and f2h_axi (fpga2hps, the GPU's and the chip
#      mirror's memory master) with its own clock and reset (f2h_clk / f2h_rst: the GPU's clock domain);
#   4. keeps everything else exactly as the GHRD has it: clk_100, rst_in, user_rst_clkgate_0, the EMIF, hps_io,
#      h2f_reset, h2f_warm_reset_handshake, f2h_irq1_in, ninit_done.
# The HPS subsystem itself (agilex_hps.ip, emif_io96b_hps.ip, f2sdram_adapter.ip, hps_subsys.qsys) is NOT touched:
# it is the GHRD's, moved to the DE25-Nano's device (A5EB013BB23BE4SCS) and upgraded by Quartus. That is what the
# HPS IO hash is computed over, so this system keeps the board's hash.
#
# HOW (in a scratch copy of the GHRD, Quartus Prime Pro 26.1.1):
#     qsys-script --script=de25_hps_system.tcl --quartus-project=<a project pinning A5EB013BB23BE4SCS>
#     qsys-generate qsys_top_min_bigmig.qsys --synthesis=VERILOG '--family="Agilex 5"' --part=A5EB013BB23BE4SCS ...
package require -exact qsys 18.1
set_validation_property AUTOMATIC_VALIDATION false

load_system qsys_top.qsys

# the GHRD's interconnect settings on its own f2sdram connection (burst adapter, latency, resets): fb_bridge's
# connection takes the same, so the port behaves as the GHRD set it up
set f2s_conn ext_hps_f2sdram_master.expanded_master/subsys_hps.f2sdram_adapter_axi4_sub
set f2s_params {}
foreach p [get_connection_parameters $f2s_conn] {
    if {![string equal $p baseAddress]} { lappend f2s_params $p [get_connection_parameter_value $f2s_conn $p] }
}

# 1. the GHRD's demonstration logic
foreach inst {subsys_periph subsys_debug ocm ext_hps_f2sdram_master ace5lite_cache_coherency_translator_0} {
    remove_instance $inst
}
foreach ifc {button_pio_external_connection dipsw_pio_external_connection led_pio_external_connection} {
    if {[lsearch [get_interfaces] $ifc] >= 0} { remove_interface $ifc }
}

# 2. fb_bridge: the framebuffer's way into the HPS f2sdram port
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

add_connection clk_100.out_clk fb_bridge.clk
add_connection rst_in.out_reset fb_bridge.reset
add_connection fb_bridge.m0 subsys_hps.f2sdram_adapter_axi4_sub
set_connection_parameter_value fb_bridge.m0/subsys_hps.f2sdram_adapter_axi4_sub baseAddress 0x0000
foreach {p v} $f2s_params {
    if {[catch {set_connection_parameter_value fb_bridge.m0/subsys_hps.f2sdram_adapter_axi4_sub $p $v}]} { puts "note: $p not settable" }
}
add_interface fb_ram avalon slave
set_interface_property fb_ram EXPORT_OF fb_bridge.s0

# 3. the HPS bridges, out to the top
add_interface lwh2f axi4 start
set_interface_property lwh2f EXPORT_OF subsys_hps.lwhps2fpga
add_interface h2f axi4 start
set_interface_property h2f EXPORT_OF subsys_hps.hps2fpga
add_interface f2h_axi ace5lite end
set_interface_property f2h_axi EXPORT_OF subsys_hps.fpga2hps
remove_connection clk_100.out_clk/subsys_hps.fpga2hps_clk
remove_connection rst_in.out_reset/subsys_hps.fpga2hps_rst
add_interface f2h_clk clock sink
set_interface_property f2h_clk EXPORT_OF subsys_hps.fpga2hps_clk
add_interface f2h_rst reset sink
set_interface_property f2h_rst EXPORT_OF subsys_hps.fpga2hps_rst

save_system qsys_top_min_bigmig.qsys
puts "DE25-HPS-SYSTEM-OK"
