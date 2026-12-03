//============================================================================
//  de25_board_i2c_lw.sv -- the HPS side of de25_board_i2c: the board I2C services' registers, one 128-byte slot of
//  a core's LW register block (LW H2F 0x2000_0000 + 0x1_0480).
//
//  Copyright (C) 2026 Ruben Aparicio (@raparici)
//
//  This program is free software: you can redistribute it and/or modify it under the terms of
//  the GNU General Public License as published by the Free Software Foundation, either version 3
//  of the License, or (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY;
//  without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.
//  See the GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License along with this program.
//  If not, see <https://www.gnu.org/licenses/>.
//
//----------------------------------------------------------------------------
//  THE SLOT (word = byte offset / 4 inside it). Main's fan control is its user.
//    +0  R  'I2C2' (0x49324332, the layout's version)
//    +4  R  status {mirror passes [31:24], mirror aborts [23:16], passthrough busy [15], last command refused [14],
//           last command NACKed [13], 0, watchdog fired [11], watchdog armed [10], 0, FAN_ALERT_n now [7],
//           FAN_ALERT_n seen low [6], last mirror pass clean [5], a pass in progress [4], the HDMI set-up READY [3], 0}
//    +8  W  passthrough command {read [30], 7-bit address [22:16], register [15:8], data [7:0]}; ignored while busy;
//           0x39 (the ADV7513) and 0x00 are refused by de25_board_i2c. Only a FULL-WORD write (all four byte strobes)
//           starts it; a narrower write merges into the word and starts nothing. Kicks the watchdog.
//           R: the last command written
//    +C  R  result {command count [31:24], refused [9], NACK [8], data read [7:0]}
//    +10 RW watchdog {arm [31], timeout in seconds [15:0]}; a write kicks it
//    +14 RW watchdog action 0 {valid [24], address [22:16], register [15:8], value [7:0]}; +18 action 1; +1C action 2
//    +20 W  kick the watchdog (any value)
//    +40..+7C R the fan controller's registers 0x00..0x3F (mirror), four a word, register 4n+k in byte k of word
//           +40+4n, refreshed once a second in one clock of de25_board_i2c's clock: read the pass count before and
//           after a dump and retry if it moved.
//
//  THE PORT. One access at a time from the host block: `rd` / `wr` are one-clock strobes with `word`, `wdata`,
//  `wstrb` steady; a write completes at once, a read answers with `rdone` (one clock) two clocks after its strobe,
//  `rdata` valid from then until the next read. The host must wait for `rdone`: the word is selected in its own
//  register stage, away from the host's read multiplexer (timing on the 100 MHz LW clock), one 32-bit stage only
//  (area). Everything on `clk`; the toggles to and from de25_board_i2c's clock are synchronised there and here.
//============================================================================

module de25_board_i2c_lw
(
	input             clk,
	input             reset_n,

	// the host block's register port
	input             rd,
	input             wr,
	input       [4:0] word,
	input      [31:0] wdata,
	input       [3:0] wstrb,
	output     [31:0] rdata,
	output reg        rdone,

	// de25_board_i2c (its own clock domain)
	input     [511:0] fan_dump,
	input      [31:0] fan_status,
	output reg        pt_req_tgl,
	output reg [31:0] pt_cmd,
	input             pt_done_tgl,
	input       [9:0] pt_result,
	output reg [31:0] wd_cfg,
	output reg        wd_kick_tgl,
	output reg [24:0] wd_act0,
	output reg [24:0] wd_act1,
	output reg [24:0] wd_act2
);

// a byte-strobed update of a 32-bit register
function [31:0] wmask;
	input [31:0] cur, val;
	input  [3:0] be;
	integer i;
	begin
		for(i = 0; i < 4; i = i + 1) wmask[i*8 +: 8] = be[i] ? val[i*8 +: 8] : cur[i*8 +: 8];
	end
endfunction

(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg   [2:0] ptdone_s;                 // pt_done_tgl synchronised
reg   [7:0] pt_count;
wire        pt_busy = (pt_req_tgl != ptdone_s[1]);
reg   [4:0] r_word;
reg         r_ph;                     // a read in flight: the word is being selected
reg  [31:0] r_q;                      // the selected word (= rdata)
assign rdata = r_q;

always @(posedge clk or negedge reset_n) begin
	if(!reset_n) begin
		ptdone_s    <= 0;
		pt_count    <= 0;
		pt_req_tgl  <= 0;
		pt_cmd      <= 0;
		wd_cfg      <= 0;
		wd_kick_tgl <= 0;
		wd_act0     <= 0;
		wd_act1     <= 0;
		wd_act2     <= 0;
		r_word      <= 0;
		r_ph        <= 0;
		r_q         <= 0;
		rdone       <= 0;
	end
	else begin
		ptdone_s <= {ptdone_s[1:0], pt_done_tgl};
		if(ptdone_s[2] != ptdone_s[1]) pt_count <= pt_count + 8'd1;
		rdone <= 0;

		if(wr && !word[4]) begin
			case(word[3:0])
				2: if(!pt_busy) begin
						pt_cmd <= wmask(pt_cmd, wdata, wstrb);
						if(wstrb == 4'hF) begin pt_req_tgl <= ~pt_req_tgl; wd_kick_tgl <= ~wd_kick_tgl; end
					end
				4: begin wd_cfg <= wmask(wd_cfg, wdata, wstrb); wd_kick_tgl <= ~wd_kick_tgl; end
				5: wd_act0 <= wmask({7'd0, wd_act0}, wdata, wstrb);
				6: wd_act1 <= wmask({7'd0, wd_act1}, wdata, wstrb);
				7: wd_act2 <= wmask({7'd0, wd_act2}, wdata, wstrb);
				8: wd_kick_tgl <= ~wd_kick_tgl;
				default:;
			endcase
		end

		// a read: strobe (the word index captured) -> the word selected into r_q, rdone the clock after
		if(rd) begin r_word <= word; r_ph <= 1; end
		else if(r_ph) begin
			r_ph  <= 0;
			rdone <= 1;
			if(r_word[4]) r_q <= fan_dump[r_word[3:0]*32 +: 32];
			else case(r_word[3:0])
				0: r_q <= 32'h49324332;                       // 'I2C2'
				1: r_q <= {fan_status[31:16], pt_busy, pt_result[9:8], fan_status[12:0]};
				2: r_q <= pt_cmd;
				3: r_q <= {pt_count, 14'd0, pt_result};
				4: r_q <= wd_cfg;
				5: r_q <= {7'd0, wd_act0};
				6: r_q <= {7'd0, wd_act1};
				7: r_q <= {7'd0, wd_act2};
				default: r_q <= 0;
			endcase
		end
	end
end

endmodule
