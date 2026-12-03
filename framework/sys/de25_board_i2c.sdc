#============================================================================
#  Copyright 2026 Ruben Aparicio (@raparici)
#
#  This program is free software: you can redistribute it and/or modify it under the terms of
#  the GNU General Public License as published by the Free Software Foundation, either version 3
#  of the License, or (at your option) any later version.
#
#  This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
#  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
#  See the GNU General Public License for more details.
#
#  You should have received a copy of the GNU General Public License along with this program.
#  If not, see <https://www.gnu.org/licenses/>.
#============================================================================

# de25_board_i2c.sdc -- the clock crossings between de25_board_i2c (its own clock, the 50 MHz board oscillator) and its
# HPS side de25_board_i2c_lw (the LW bridge's clock).
#
# Every crossing is a designed one, and each kind gets the constraint that matches it -- named registers only:
#  1. the four synchroniser chains (request / kick toggles and the watchdog's arm bit into the I2C clock; the done
#     toggle into the LW clock): their FIRST stage is not timed. The chains carry SYNCHRONIZER_IDENTIFICATION FORCED in
#     the RTL, so the metastability report lists them.
#  2. the steady data words (the command, the watchdog's words and actions into the I2C clock; the mirror, the status
#     bits and the result into the LW clock): each is written several destination clocks before the toggle that
#     announces it, or changes once a second and is read with a pass-count check. Setup stays constrained: max delay
#     10 ns (half a 50 MHz period; the word arrives well before the two-flip-flop toggle does); hold is relaxed to a
#     -10 ns min delay -- still analysed, but not against the PLL's compensation skew between the 50 MHz pin clock and
#     the LW clock, which is no hold relationship for a word that is not sampled near its change. A blanket false path
#     is deliberately not used: it would hide a real setup problem on a data word. (Quartus Pro has no "-datapath_only".)
# Instance names: the master is `u_board_i2c` in the top; the slot's instance name ends in `board_i2c_lw` (inside
# the core's LW register block) -- the leading `*` matches only that instance prefix.

# 1. synchroniser first stages
set_false_path -to [get_registers -nowarn {u_board_i2c|ptreq_s[0] u_board_i2c|wdkick_s[0] u_board_i2c|wdarm_s[0]}]
set_false_path -to [get_registers -nowarn {*board_i2c_lw|ptdone_s[0]}]

# 2. steady data words
set bi2c_lw_words [get_registers -nowarn {*board_i2c_lw|pt_cmd[*] *board_i2c_lw|wd_cfg[*] *board_i2c_lw|wd_act0[*] *board_i2c_lw|wd_act1[*] *board_i2c_lw|wd_act2[*]}]
set bi2c_master   [get_registers -nowarn {u_board_i2c|*}]
set bi2c_m_words  [get_registers -nowarn {u_board_i2c|fan_dump[*] u_board_i2c|fseq[*] u_board_i2c|fabort[*] u_board_i2c|fok u_board_i2c|fbusy u_board_i2c|falert_seen u_board_i2c|falert_s[2] u_board_i2c|READY u_board_i2c|wd_fired u_board_i2c|wdarm_s[1] u_board_i2c|pt_result[*]}]
set bi2c_lw_reads [get_registers -nowarn {*board_i2c_lw|r_q[*]}]
if {[get_collection_size $bi2c_lw_words] > 0 && [get_collection_size $bi2c_master] > 0} {
  set_max_delay -from $bi2c_lw_words -to $bi2c_master 10.0
  set_min_delay -from $bi2c_lw_words -to $bi2c_master -10.0
}
if {[get_collection_size $bi2c_m_words] > 0 && [get_collection_size $bi2c_lw_reads] > 0} {
  set_max_delay -from $bi2c_m_words -to $bi2c_lw_reads 10.0
  set_min_delay -from $bi2c_m_words -to $bi2c_lw_reads -10.0
}
