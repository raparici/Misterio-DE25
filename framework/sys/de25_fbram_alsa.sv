//============================================================================
//  Copyright 2026 Ruben Aparicio (@raparici)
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
//============================================================================

//============================================================================
//  de25_fbram_alsa.sv -- the scaler's HPS-DDR port (fb_ram, f2sdram) shared with the ALSA player.
//
//  Upstream gives alsa.sv its own HPS-DDR port (ddr_svc on ram2). The DE25 top exports one Avalon port, fb_ram, and
//  ascal owns it and also writes through it, in 16-beat bursts. So this is a two-master arbiter, plus what ddr_svc
//  did for alsa (one 64-bit word per request, the request a toggle):
//    - master A (ascal) has the port by default and keeps it for the whole of a write burst;
//    - the ALSA request (one single-beat read, ~24k a second) takes the port at a command boundary:
//      only when nothing is presented, or what is presented is accepted in this very cycle -- a
//      command the slave has seen is never changed under waitrequest (Avalon's rule);
//    - ascal sees waitrequest high only for the cycles the port is the ALSA read's; its Avalon
//      process looks at waitrequest only while it presents a command (ascal.vhd sWRITE / sREAD), so
//      that is all it ever notices;
//    - the slave returns read beats in command order: ascal's beats outstanding when the ALSA read
//      was accepted come first, then the ALSA beat; ascal never sees that one.
//  The ALSA word is the 64-bit half of the 16-byte beat that alsa's address names (the port is
//  little-endian: byte 0 of the line in bits [7:0]).
//  Every register has a reset (Agilex ignores power-up values), and no register declared inside an always block
//  carries an initialiser (Quartus Pro Warning 16754).
//============================================================================

module de25_fbram_alsa
(
	input              clk,
	input              reset,

	// master A: ascal, its byte address already made absolute (fb_base + offset)
	input       [31:0] a_address,
	input        [4:0] a_burstcount,
	input              a_read,
	input              a_write,
	input      [127:0] a_writedata,
	input       [15:0] a_byteenable,
	output             a_waitrequest,
	output             a_readdatavalid,

	// alsa_de25's RAM side: ddr_svc's channel, one 64-bit word per ram_req toggle
	input       [31:3] b_address,
	input              b_req,
	output reg  [63:0] b_data,
	output reg         b_ready,

	// the slave: fb_ram (f2sdram, 128-bit)
	output      [31:0] s_address,
	output       [4:0] s_burstcount,
	output             s_read,
	output             s_write,
	output     [127:0] s_writedata,
	output      [15:0] s_byteenable,
	input              s_waitrequest,
	input              s_readdatavalid,
	input      [127:0] s_readdata
);

reg        gnt_b;          // the port is the ALSA read's
reg        b_pend;         // an ALSA request not yet issued
reg        b_wait;         // the ALSA read accepted, its beat not yet back
reg        b_seen;         // the last b_req toggle taken
reg [31:4] b_line;
reg        b_half;
reg  [4:0] wr_left;        // beats still owed by ascal's current write burst (0 = none open)
reg  [8:0] a_out;          // ascal's read beats outstanding
reg  [8:0] b_skip;         // ascal beats still to come back ahead of the ALSA beat

assign s_read        = gnt_b ? 1'b1 : a_read;
assign s_write       = gnt_b ? 1'b0 : a_write;
assign s_address     = gnt_b ? {b_line, 4'b0000} : a_address;
assign s_burstcount  = gnt_b ? 5'd1 : a_burstcount;
assign s_writedata   = a_writedata;
assign s_byteenable  = gnt_b ? 16'hFFFF : a_byteenable;
assign a_waitrequest = gnt_b ? 1'b1 : s_waitrequest;

wire present = s_read | s_write;
wire accept  = present & ~s_waitrequest;
wire a_wacc  = accept & ~gnt_b & a_write;
wire a_racc  = accept & ~gnt_b & a_read;
wire b_racc  = accept & gnt_b;

wire [4:0] wr_left_nx = !a_wacc        ? wr_left :
                        (wr_left == 0) ? a_burstcount - 5'd1 :
                                         wr_left - 5'd1;

wire rv_b = s_readdatavalid & b_wait & (b_skip == 0);
wire rv_a = s_readdatavalid & ~rv_b;
assign a_readdatavalid = rv_a;

always @(posedge clk) begin
	if (reset) begin
		gnt_b   <= 0;
		b_pend  <= 0;
		b_wait  <= 0;
		b_seen  <= 0;
		b_line  <= 0;
		b_half  <= 0;
		b_data  <= 0;
		b_ready <= 0;
		wr_left <= 0;
		a_out   <= 0;
		b_skip  <= 0;
	end
	else begin
		b_ready <= 0;
		wr_left <= wr_left_nx;

		// ascal's outstanding read beats (a stray beat after a reset must not wrap the count)
		if (a_racc)
			a_out <= a_out + a_burstcount - (rv_a ? 9'd1 : 9'd0);
		else if (rv_a && a_out != 0)
			a_out <= a_out - 9'd1;

		// a new ALSA request: alsa_de25 keeps one in flight, address registered with the toggle
		if (b_req != b_seen && !b_pend && !b_wait) begin
			b_seen <= b_req;
			b_pend <= 1;
			b_line <= b_address[31:4];
			b_half <= b_address[3];
		end

		// the grant: to the ALSA read at a command boundary outside a write burst, back once accepted
		if (!gnt_b) begin
			if (b_pend && wr_left_nx == 0 && (!present || accept))
				gnt_b <= 1;
		end
		else if (b_racc) begin
			gnt_b  <= 0;
			b_pend <= 0;
			b_wait <= 1;
			b_skip <= a_out - (rv_a && a_out != 0 ? 9'd1 : 9'd0);
		end

		if (b_wait && !b_racc) begin
			if (rv_b) begin
				b_wait  <= 0;
				b_data  <= b_half ? s_readdata[127:64] : s_readdata[63:0];
				b_ready <= 1;
			end
			else if (rv_a && b_skip != 0)
				b_skip <= b_skip - 9'd1;
		end
	end
end

endmodule
