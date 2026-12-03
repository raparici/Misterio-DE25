# async_clocks.sdc -- the DE25-Nano tops' PLL islands, declared asynchronous to each other.
# Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-2.0-or-later, as MiSTer's framework.
#
# Read it LAST (the last SDC_FILE of the .qsf): the PLL output clocks it names are created by the IP SDC files, and a
# get_clocks that runs before them matches nothing, without an error.
#
# The islands, each one PLL (a revision has the ones its top instantiates):
#   pll_inst      the system clock, 100 MHz, from CLOCK2_50
#   u_AV_PLL      video and audio, from CLOCK0_50
#   u_emu|pll|*   the core's own PLL, whatever the core calls it
#   sdram_pll_i   the SDRAM board's controller
# Their clocks have no fixed phase relation, and every crossing between them goes through a synchroniser or a dual-clock
# memory, so STA must not time them as synchronous: one set_clock_groups -asynchronous over the islands that exist.
# The outputs of ONE PLL stay in one group and stay timed against each other.
# A PLL's internal reference node (tennm_ph2_iopll|ref_clk0) shows up as a clock of its own; its paths to the same PLL's
# outputs are internal to the IOPLL and are cut.
# A collection handle is never an empty list, so presence is tested with get_collection_size.

set_time_format -unit ns -decimal_places 3

proc de25_n {c} {
    if {$c eq ""} { return 0 }
    return [get_collection_size $c]
}

set isl_sys   [get_clocks -nowarn { pll_inst|iopll_0_outclk0 pll_inst|iopll_0_refclk \
                                    pll_inst|iopll_0_m_cnt_clk pll_inst|iopll_0_n_cnt_clk }]
set isl_av    [get_clocks -nowarn { u_AV_PLL|iopll_0_outclk0 u_AV_PLL|iopll_0_outclk1 u_AV_PLL|iopll_0_refclk \
                                    u_AV_PLL|iopll_0_m_cnt_clk u_AV_PLL|iopll_0_n_cnt_clk }]
set isl_core  [get_clocks -nowarn { u_emu|pll|*outclk* u_emu|pll|*_cnt_clk }]
set isl_sdram [get_clocks -nowarn { sdram_pll_i|sdram_pll_outclk0 sdram_pll_i|sdram_pll_outclk1 \
                                    sdram_pll_i|sdram_pll_m_cnt_clk sdram_pll_i|sdram_pll_n_cnt_clk }]

set groups {}
foreach isl [list $isl_sys $isl_av $isl_core $isl_sdram] {
    if {[de25_n $isl] > 0} { lappend groups -group $isl }
}
if {[llength $groups] >= 4} {
    eval set_clock_groups -asynchronous $groups
}

foreach {ref out} {
    { pll_inst|iopll_0|tennm_ph2_iopll|ref_clk0 }     { pll_inst|iopll_0_outclk0 }
    { u_AV_PLL|iopll_0|tennm_ph2_iopll|ref_clk0 }     { u_AV_PLL|iopll_0_outclk0 u_AV_PLL|iopll_0_outclk1 }
    { u_emu|pll|*|tennm_ph2_iopll|ref_clk0 }          { u_emu|pll|*outclk* }
    { sdram_pll_i|sdram_pll|tennm_ph2_iopll|ref_clk0 } { sdram_pll_i|sdram_pll_outclk0 }
} {
    set r [get_clocks -nowarn $ref]
    set o [get_clocks -nowarn $out]
    if {[de25_n $r] > 0 && [de25_n $o] > 0} { set_false_path -from $r -to $o }
}

# The HDMI transmitter's interrupt line, registered at the pin on the 50 MHz board clock (hdmi_tx_int_q) by the tops that
# use the framework's LW block, is read by software through the mailbox's gp_in word (lwh2f_periph_inst|mailbox_i): a
# quasi-static level, so the crossing is not timed. A top without that block matches nothing.
set hdmi_int_src [get_registers -nowarn { hdmi_tx_int_q }]
set hdmi_int_dst [get_registers -nowarn { lwh2f_periph_inst|mailbox_i|readdata* }]
if {[de25_n $hdmi_int_src] > 0 && [de25_n $hdmi_int_dst] > 0} { set_false_path -from $hdmi_int_src -to $hdmi_int_dst }
