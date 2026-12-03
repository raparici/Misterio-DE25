//============================================================================
//
//  ALSA sound support for MiSTer
//  (c)2019,2020 Alexey Melnikov
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 2 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program; if not, write to the Free Software Foundation, Inc.,
//  51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
//
//============================================================================

// Modified by Ruben Aparicio (@raparici), 2026, for BigMig on the DE25-Nano: the descriptor from the LW bridge's register block instead of the HPS SPI master, no power-up values (Quartus Pro / Agilex), declarations before use, two sample-rate fixes; the changes are under the licence above.

//
//  alsa_de25.sv -- upstream's sys/alsa.sv for the DE25-Nano. The player below is upstream's, line for line; two
//  deltas, each with its reason (and two rate fixes, commented where they are):
//
//  1. NO SPI. Upstream's driver (Linux-Kernel_MiSTer sound/drivers/MiSTer-audio-spi.c) sends the
//     buffer descriptor {addr, len, wptr} over the Cyclone V HPS SPI master, routed into the fabric
//     (cyclonev_hps_interface_peripheral_spi_master), and reads {rptr, hurryup} back. Routing an
//     Agilex 5 HPS SPI master to the fabric changes the HPS IO configuration, and every DE25 core
//     must keep the flashed HPS IO hash. So the descriptor comes in as a WORD from the LW bridge's
//     register block (de25_lw_regs.sv, 0x1_0400: the DE25 MrAudio driver writes it), latched
//     there as one 61-bit value at the WPTR write -- the atomicity the SPI transfer gave -- and the
//     word the SPI read returned goes back out as `status`, bit for bit. Run on the register
//     block's clock, the descriptor needs no crossing; upstream's two-sample agreement (data1/data2)
//     stays, as it is.
//  2. AGILEX + QUARTUS PRO. Initialised regs declared inside an always block are constant-folded by
//     Quartus Pro (Warning 16754), and Agilex ignores power-up values:
//     every such initialiser is gone, and what upstream leaves to power-up is reset explicitly.
//     And every reg is declared above its first use (upstream uses buf_rptr, hurryup and ce_sample
//     first): Quartus Pro drops drivers declared late (Warnings 16746/16788), Icarus refuses them.
//
//============================================================================

module alsa_de25
#(
	parameter CLK_RATE = 24576000
)
(
	input             reset,
	input             clk,

	output reg [31:3] ram_address,
	input      [63:0] ram_data,
	output reg        ram_req,
	input             ram_ready,

	input      [60:0] info,          // {wptr[18:3], len[18:3], addr[31:3]}: upstream's buf_info
	output     [31:0] status,        // upstream's spi_out: {rptr[18:3], hurryup, 8'h00}

	output reg [15:0] pcm_l,
	output reg [15:0] pcm_r
);

reg  [2:0] hurryup;
reg [18:3] buf_rptr;
reg        ce_sample;
reg [31:0] acc;

wire [60:0] buf_info = info;

assign status = {5'd0, buf_rptr, hurryup, 8'h00};


reg [31:3] buf_addr;
reg [18:3] buf_len;
reg [18:3] buf_wptr;

always @(posedge clk) begin
	reg [60:0] data1,data2;

	if(reset) begin
		data1 <= 0;
		data2 <= 0;
		{buf_wptr,buf_len,buf_addr} <= 0;
	end
	else begin
		data1 <= buf_info;
		data2 <= data1;
		if(data2 == data1) {buf_wptr,buf_len,buf_addr} <= data2;
	end
end

always @(posedge clk) begin
	reg [18:3] len;
	reg  [1:0] ready;
	reg [63:0] readdata;
	reg        got_first;
	reg  [7:0] ce_cnt;
	reg  [1:0] state;

	if(reset) begin
		ready     <= 0;
		ce_cnt    <= 0;
		state     <= 0;
		got_first <= 0;
		len       <= 0;
		hurryup   <= 0;
		buf_rptr  <= 0;
		ram_req   <= 0;
		pcm_l     <= 0;
		pcm_r     <= 0;
	end
	else begin

		//ramp up
		if(len[18:14] && (hurryup < 1)) hurryup <= 1;
		if(len[18:16] && (hurryup < 2)) hurryup <= 2;
		if(len[18:17] && (hurryup < 4)) hurryup <= 4;

		//ramp down
		if(!len[18:15] && (hurryup > 2)) hurryup <= 2;
		if(!len[18:13] && (hurryup > 1)) hurryup <= 1;
		// The servo lets go below 8 KB, not upstream's 1 KB: BigMig's feeder keeps 5-9 KB queued while sound plays, so
		// upstream's threshold would keep the rate raised after a single burst until playback stops.
		if(!len[18:13]) hurryup <= 0;

		if(ce_sample && ~&ce_cnt) ce_cnt <= ce_cnt + 1'd1;

		case(state)
		0: if(!ce_sample) begin
				if(ready) begin
					if(ce_cnt) begin
						{readdata[31:0],pcm_r,pcm_l} <= readdata;
						ready <= ready - 1'd1;
						ce_cnt <= ce_cnt - 1'd1;
					end
				end
				else if(buf_rptr != buf_wptr) begin
					if(~got_first) begin
						buf_rptr <= buf_wptr;
						got_first <= 1;
					end
					else begin
						ram_address <= buf_addr + buf_rptr;
						ram_req <= ~ram_req;
						buf_rptr <= buf_rptr + 1'd1;
						len <= (buf_wptr < buf_rptr) ? (buf_len + buf_wptr - buf_rptr) : (buf_wptr - buf_rptr);
						state <= 1;
					end
				end
				else begin
					len     <= 0;
					ce_cnt  <= 0;
					hurryup <= 0;
				end
			end
		1: if(ram_ready) begin
				ready <= 2;
				readdata <= ram_data;
				if(buf_rptr >= buf_len) buf_rptr <= buf_rptr - buf_len;
				state <= 0;
			end
		endcase
	end
end

always @(posedge clk) begin
	if(reset) begin
		acc <= 0;
		ce_sample <= 0;
	end
	else begin
		ce_sample <= 0;
		acc <= acc + 48000 + {hurryup,6'd0};
		if(acc >= CLK_RATE) begin
			// The step is kept on the wrap cycle too. Upstream writes acc - CLK_RATE here, dropping that cycle's 48000: one step
			// lost per sample, a rate of 48000 x (1 - 48000/CLK_RATE) (47976.96 Hz at 100 MHz), which upstream's hurryup servo
			// hides; BigMig times its sound by this sink, so the rate must be exact.
			acc <= acc + 48000 + {hurryup,6'd0} - CLK_RATE;
			ce_sample <= 1;
		end
	end
end

endmodule
