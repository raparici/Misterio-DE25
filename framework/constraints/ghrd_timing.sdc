#****************************************************************************
#
# SPDX-License-Identifier: MIT-0
# Copyright(c) 2019-2021 Intel Corporation.
#
#****************************************************************************
#
# Sample SDC for Agilex GHRD.
#
#****************************************************************************

set_time_format -unit ns -decimal_places 3

# 50MHz board input clock, 150MHz for EMIF refclk
create_clock -name MAIN_CLOCK -period 20 [get_ports CLOCK2_50]
create_clock -name EMIF_REF_CLOCK -period "166.6666MHz" [get_ports DDR4_REFCLK_p]

set_false_path -from [get_ports {CPU_RESET_n}]

# sourcing JTAG related SDC
source ./jtag.sdc

# FPGA IO port constraints
set_false_path -from [get_ports {KEY[*]}] -to *
set_false_path -from [get_ports {SW[*]}] -to *
set_false_path -from [get_ports {LEDR[*]}] -to *
set_false_path -from * -to [get_ports {LEDR[*]}]

# False Path between debounced and reset synchronizer
set_false_path -from fpga_reset_n_debounced -to {soc_inst|rst_controller_*|altera_reset_synchronizer_int_chain[1]}

# ---------------------------------------------------------------------------
# NOTE: Async PLL clock-domain grouping (pll_inst / u_AV_PLL / u_emu|pll nes_pll)
# is intentionally NOT placed here. ghrd_timing.sdc is read by TimeQuest BEFORE
# the AV_PLL and nes_pll IP-generated SDC files (the IPs whose .ip entries follow
# this SDC in the QSF), so those PLL output clocks do not yet exist at this point
# and any get_clocks here would silently match zero elements (Warning 332174/332049).
# The clock-group / IOPLL-internal false-path constraints therefore live in
# async_clocks.sdc, which is added as the LAST SDC_FILE in the QSF (after every PLL .ip)
# so that all generated PLL clocks are present when it is parsed.
# ---------------------------------------------------------------------------

