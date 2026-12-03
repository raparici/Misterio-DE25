# de25_plls.tcl -- BigMig's five IOPLLs as Intel altera_iopll variants (.ip files), created by qsys-script from the
# parameters below, so the core reads no PLL variant made by anyone else.
#
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
#
#   ip_pll/pll/pll.ip                    pll_inst      system clock: 50 -> 100 MHz (direct)
#   ip_pll/AV_PLL/AV_PLL.ip              u_AV_PLL      HDMI pixel 148.5 MHz + audio 12.272727 MHz (normal mode)
#   ip_pll/lab_pal_pll/lab_pal_pll.ip    u_emu|pll     Amiga PAL pair 113.50064 / 28.37516 MHz
#   ip_pll/lab_ntsc_pll/lab_ntsc_pll.ip  u_emu|pll_ntsc Amiga NTSC pair 114.545454 / 28.636363 MHz (VCO 2520 fixed)
#   ip_pll/bm25_gpu_pll/bm25_gpu_pll.ip  u_gpu_pll     the GPU, 180 MHz (VCO 2700 fixed; N 1, M 54, C 15)
# All integer-N, 50 MHz reference, locked output on; every parameter away from altera_iopll 21.1.0's defaults is set
# here. Placement is the .qsf's job (never IOPLL_X63_Y53_*: the HPS EMIF bank, whose use moves the HPS IO hash). The
# inner instance names are part of the netlist hierarchy the .qsf and the SDC files name, so they are kept.
#
# Run in a scratch project pinning A5EB013BB23BE4SCS (Quartus Prime Pro 26.1.1):
#     qsys-script --script=de25_plls.tcl --quartus-project=<project>
#     qsys-generate ip_pll/<name>/<name>.ip --synthesis=VERILOG ... (each)
package require -exact qsys 18.1

create_system bm25_plls
set_project_property DEVICE_FAMILY {Agilex 5}
set_project_property DEVICE A5EB013BB23BE4SCS

proc bm25_pll {comp inner version params} {
    file mkdir ip_pll/$comp
    add_component $comp ip_pll/$comp/$comp.ip altera_iopll $inner $version
    load_component $comp
    foreach {k v} $params { set_component_parameter_value $k $v }
    save_component
}

set common {gui_pll_mode {Integer-N PLL} gui_reference_clock_frequency 50.0 gui_use_locked true}

bm25_pll pll iopll_0 21.1.0 [concat $common {
    gui_operation_mode direct gui_number_of_clocks 1 gui_output_clock_frequency0 100.0
    gui_pll_type S10_Simple gui_simulation_type false gui_pll_auto_reset true gui_fractional_cout 32
    gui_frac_multiply_factor 1 gui_cascade_outclk_index 5 gui_reference_clock_frequency_ps 20000.0 }]
bm25_pll AV_PLL iopll_0 21.1.0 [concat $common {
    gui_operation_mode normal gui_number_of_clocks 2
    gui_output_clock_frequency0 148.5 gui_output_clock_frequency1 12.272727 gui_output_clock_frequency2 1.0
    gui_output_clock_frequency_ps0 6734.007 gui_output_clock_frequency_ps1 81481.483 gui_output_clock_frequency_ps2 1000000.0
    gui_pll_type S10_Simple gui_simulation_type false gui_fractional_cout 32 gui_frac_multiply_factor 1
    gui_cascade_outclk_index 5 gui_reference_clock_frequency_ps 20000.0 }]
bm25_pll lab_pal_pll lab_pal_pll 21.1.0 [concat $common {
    gui_operation_mode direct gui_number_of_clocks 2
    gui_output_clock_frequency0 113.50064 gui_output_clock_frequency1 28.37516
    gui_cascade_outclk_index 5 gui_divide_factor_c0 21 gui_divide_factor_c1 168 }]
bm25_pll lab_ntsc_pll lab_ntsc_pll 21.1.0 [concat $common {
    gui_operation_mode direct gui_number_of_clocks 2 gui_fix_vco_frequency true gui_fixed_vco_frequency 2520.0
    gui_output_clock_frequency0 114.545454 gui_output_clock_frequency1 28.636363
    gui_cascade_outclk_index 5 gui_divide_factor_c0 21 gui_divide_factor_c1 168
    gui_vco_frequency 2520.0 gui_fixed_vco_frequency_ps 396.825 }]
bm25_pll bm25_gpu_pll bm25_gpu_pll 21.1.0 [concat $common {
    gui_operation_mode direct gui_number_of_clocks 1 gui_fix_vco_frequency true gui_fixed_vco_frequency 2700.0
    gui_output_clock_frequency0 180.0 gui_vco_frequency 2700.0 gui_fixed_vco_frequency_ps 370.37 }]

puts "DE25-PLLS-OK"
