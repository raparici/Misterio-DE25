// de25_fb_bridge.v -- the scaler's frame-buffer port inside BigMig's Platform Designer system (fb_bridge).
//
// Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-3.0-or-later (see de25/de25_lw_regs.sv for the notice).
//
// fb_bridge is declared as an altera_avalon_mm_bridge (128-bit data, 32-bit byte address, 5-bit burstcount) by
// de25/hps/de25_hps_system_altera.tcl; BigMig supplies the module the generated top instantiates: a zero-latency
// pass-through from s0 (fb_ram, driven by ascal) to m0 (the pipelined interconnect towards the HPS F2SDRAM port).
// Nothing is stored, so clk and reset are unused.

module qsys_top_fb_bridge
(
	input  wire         clk,
	input  wire         reset,

	// s0: the frame-buffer slave
	output wire         s0_waitrequest,
	output wire [127:0] s0_readdata,
	output wire         s0_readdatavalid,
	input  wire   [4:0] s0_burstcount,
	input  wire [127:0] s0_writedata,
	input  wire  [31:0] s0_address,
	input  wire         s0_write,
	input  wire         s0_read,
	input  wire  [15:0] s0_byteenable,
	input  wire         s0_debugaccess,

	// m0: towards the interconnect
	input  wire         m0_waitrequest,
	input  wire [127:0] m0_readdata,
	input  wire         m0_readdatavalid,
	output wire   [4:0] m0_burstcount,
	output wire [127:0] m0_writedata,
	output wire  [31:0] m0_address,
	output wire         m0_write,
	output wire         m0_read,
	output wire  [15:0] m0_byteenable,
	output wire         m0_debugaccess
);

// command and write data: forward
assign m0_address     = s0_address;
assign m0_burstcount  = s0_burstcount;
assign m0_read        = s0_read;
assign m0_write       = s0_write;
assign m0_writedata   = s0_writedata;
assign m0_byteenable  = s0_byteenable;
assign m0_debugaccess = s0_debugaccess;

// flow control and read data: back
assign s0_waitrequest   = m0_waitrequest;
assign s0_readdata      = m0_readdata;
assign s0_readdatavalid = m0_readdatavalid;

endmodule
