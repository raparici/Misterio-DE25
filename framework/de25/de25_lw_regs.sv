//============================================================================
//  de25_lw_regs.sv -- the DE25-Nano's register window on the HPS lightweight bridge (LW H2F).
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
//  WHAT IT IS. On the DE10-Nano the HPS talks to a MiSTer core through the Cyclone V's
//  general-purpose registers (cyclonev_hps_interface_mpu_general_purpose: gp_out / gp_in, see
//  Template_MiSTer sys/sys_top.v). Agilex 5 has no such atom, so this block puts the same two
//  words -- and the few other registers the DE25 software stack reads -- behind the LW H2F
//  bridge, as an AXI4 slave the HPS reaches at 0x2000_0000 + offset.
//
//  The register map below is what Main, the Linux side (the fabric-readiness check, the frame-buffer
//  set-up, the core overlay's serial node) and the ALSA driver read and write; the gp_out / gp_in
//  contract is upstream's sys_top.v. Every block is decoded on its own 32-byte slot (the I2C block on
//  four); any other address reads 0 and ignores writes, and EVERY access gets an OKAY response --
//  an error response on this bridge is an SError on the HPS, i.e. a kernel panic.
//
//  THE MAP (offsets in the LW window; 29-bit AXI addresses)
//    0x0001_0000  sysid     +0 R  0xACD5CAFE (the value the fabric-readiness guard checks; the
//                                 Terasic GHRD's system ID), +4 R 0
//    0x0001_0060  buttons   +0 R  button_in          (a PIO-style data register)
//    0x0001_0070  switches  +0 R  dipsw_in
//    0x0001_0080  leds      +0 RW led_out (reset 0)
//    0x0001_0100  mailbox   +0  RW gp_out          (byte strobes honoured)
//                           +4  R  gp_in, or the core magic {24'h5CA623, MBOX_CORE_TYPE} while
//                                  gp_out[31] = 0 -- upstream's "FPGA is initialised" handshake
//                           +1C R  the core magic, unconditionally
//    0x0001_0200  fbcfg     the same three registers, a second instance: gp_out = ascal's buffer
//                           base (mister-fb) and, in its low nibble, a read selector for gp_in;
//                           core magic {24'h5CA623, FBCFG_CORE_TYPE} (0x5CA623FB: scaler.cpp)
//    0x0001_0300  uart      8 words, de25_uart16550 (ns16550a, reg-shift 2), the Amiga serial port
//    0x0001_0400  alsa      only with ALSA_EN: +0 ADDR, +4 LEN, +8 WPTR (writing it latches all
//                           three into alsa_info at once), +C R alsa_status, +10 R 'ALSA'
//    0x0001_0420  lp4b      only with LP4B_WIN_EN: +0 R 'LP4B', +4 R lp4b_status, +8 R lp4b_base,
//                           +C R lp4b_counts, +10 R lp4b_flags (+4 / +C / +10 read 0: instruments, not built here)
//    0x0001_0480  i2c       only with FAN_EN: 128 bytes, the board I2C services of de25_board_i2c (the ADV7513
//                           set-up's status; the fan controller, a TI AMC6821 at 0x2E on the FPGA's HDMI I2C bus:
//                           passthrough, watchdog, register mirror). The slot is de25_board_i2c_lw, whose header
//                           holds the word layout ('I2C2' at +0).
//    0x0400_0000  window    only with LP4B_WIN_EN: 64 MB of the fabric LPDDR4B, one 32-bit access
//    -0x07FF_FFFF           at a time through win_* (answered when the memory answers: win_done)
//
//  HOW. Two halves:
//   - an AXI4 front end that serves one transaction at a time (reads and writes alternate when
//     both wait), walks bursts beat by beat (FIXED, INCR and WRAP addressing, any AxSIZE up to the
//     bus width) and turns every beat into ONE access strobe (acc_rd / acc_wr) on a plain
//     register port, then waits for that access's acc_done;
//   - the register back end: every local block answers one clock after its strobe (its read data
//     registered), the I2C slot when its rdone comes, the LPDDR4B window when win_done comes. Read
//     side effects (the UART's FIFO pop) therefore happen exactly once per beat.
//  Everything runs on `clk` (the LW bridge's clock); gp_in / fbcfg_gp_in are sampled as they are,
//  like the Cyclone V GPI: the HPS protocol keeps them steady while it reads them.
//============================================================================

module de25_lw_regs
#(
	parameter        ALSA_EN         = 0,             // 1: the 0x1_0400 ALSA descriptor answers
	parameter        LP4B_WIN_EN     = 0,             // 1: the 0x1_0420 info block and the 0x0400_0000 window
	parameter        FAN_EN          = 0,             // 1: the 0x1_0480 board I2C services answer
	parameter  [7:0] MBOX_CORE_TYPE  = 8'hA4,         // upstream's "generic core"
	parameter  [7:0] FBCFG_CORE_TYPE = 8'hFB,
	parameter [31:0] SYSID           = 32'hACD5CAFE
)
(
	input             clk,
	input             reset_n,

	// AXI4 slave (the LW H2F master)
	input       [3:0] s_awid,
	input      [28:0] s_awaddr,
	input       [7:0] s_awlen,
	input       [2:0] s_awsize,
	input       [1:0] s_awburst,
	input             s_awlock,
	input       [3:0] s_awcache,
	input       [2:0] s_awprot,
	input             s_awvalid,
	output            s_awready,
	input      [31:0] s_wdata,
	input       [3:0] s_wstrb,
	input             s_wlast,
	input             s_wvalid,
	output            s_wready,
	output reg  [3:0] s_bid,
	output      [1:0] s_bresp,
	output            s_bvalid,
	input             s_bready,
	input       [3:0] s_arid,
	input      [28:0] s_araddr,
	input       [7:0] s_arlen,
	input       [2:0] s_arsize,
	input       [1:0] s_arburst,
	input             s_arlock,
	input       [3:0] s_arcache,
	input       [2:0] s_arprot,
	input             s_arvalid,
	output            s_arready,
	output reg  [3:0] s_rid,
	output reg [31:0] s_rdata,
	output      [1:0] s_rresp,
	output            s_rlast,
	output            s_rvalid,
	input             s_rready,

	// the two general-purpose register pairs
	output reg [31:0] mailbox_gp_out,
	input      [31:0] mailbox_gp_in,
	output reg [31:0] fbcfg_gp_out,
	input      [31:0] fbcfg_gp_in,

	// board I/O registers
	input       [2:0] led_in,                         // not read: the LED register reads back itself
	output      [2:0] led_out,
	input       [3:0] dipsw_in,
	input       [3:0] button_in,

	// the Amiga UART (16550 pin side)
	output            uart_txd,
	input             uart_rxd,
	output            uart_rts_n,
	output            uart_dtr_n,
	input             uart_cts_n,
	input             uart_dsr_n,
	input             uart_dcd_n,
	output            uart_irq,

	// the ALSA player's descriptor
	output reg [60:0] alsa_info,                      // {wptr[18:3], len[18:3], addr[31:3]}
	input      [31:0] alsa_status,

	// the LPDDR4B window and its info words
	output            win_read,                       // one-clock strobes, each answered by one win_done
	output            win_write,
	output     [25:2] win_addr,
	output     [31:0] win_wdata,
	output      [3:0] win_wstrb,
	input             win_done,
	input      [31:0] win_rdata,
	input      [31:0] lp4b_base,

	// the board I2C services (de25_board_i2c, CLOCK2_50 domain)
	input     [511:0] fan_dump,
	input      [31:0] fan_status,
	output            pt_req_tgl,                     // a passthrough command: toggled, pt_cmd steady until done
	output     [31:0] pt_cmd,
	input             pt_done_tgl,
	input       [9:0] pt_result,
	output     [31:0] wd_cfg,
	output            wd_kick_tgl,
	output     [24:0] wd_act0,
	output     [24:0] wd_act1,
	output     [24:0] wd_act2
);

assign s_bresp = 2'b00;                               // always OKAY (see the header)
assign s_rresp = 2'b00;

/////////////////////////   AXI4 front end   /////////////////////////

localparam [2:0] F_IDLE  = 3'd0,                      // waiting for AR or AW
                 F_RACC  = 3'd1,                      // read beat: strobe
                 F_RWAIT = 3'd2,                      // read beat: waiting for acc_done
                 F_RDATA = 3'd3,                      // read beat: RVALID
                 F_WDATA = 3'd4,                      // write beat: WREADY
                 F_WACC  = 3'd5,                      // write beat: strobe
                 F_WWAIT = 3'd6,                      // write beat: waiting for acc_done
                 F_BRESP = 3'd7;                      // BVALID

reg   [2:0] fst;
reg  [28:0] b_addr;                                   // the current beat's address
reg   [7:0] b_left;                                   // beats left after this one
reg   [2:0] b_size;
reg   [1:0] b_burst;
reg   [7:0] b_len;
reg         w_turn;                                   // 1: a waiting AW goes before a waiting AR
reg  [31:0] acc_wdata;
reg   [3:0] acc_wstrb;

wire        acc_done;
wire [31:0] acc_rdata;

wire take_ar = (fst == F_IDLE) && s_arvalid && (~s_awvalid | ~w_turn);
wire take_aw = (fst == F_IDLE) && s_awvalid && (~s_arvalid |  w_turn);

assign s_arready = take_ar;
assign s_awready = take_aw;
assign s_wready  = (fst == F_WDATA);
assign s_rvalid  = (fst == F_RDATA);
assign s_rlast   = (fst == F_RDATA) && (b_left == 0);
assign s_bvalid  = (fst == F_BRESP);

wire acc_rd = (fst == F_RACC);
wire acc_wr = (fst == F_WACC);

// the next beat's address: FIXED stays, INCR adds the beat size, WRAP adds it inside the
// (len + 1) x size boundary (AXI allows WRAP only for 2, 4, 8 and 16 beats)
wire [28:0] b_step = 29'd1 << b_size;
wire [28:0] b_wrap = (({21'd0, b_len} + 29'd1) << b_size) - 29'd1;
wire [28:0] b_incr = b_addr + b_step;
wire [28:0] b_next = (b_burst == 2'b00) ? b_addr :
                     (b_burst == 2'b10) ? ((b_addr & ~b_wrap) | (b_incr & b_wrap)) :
                                          b_incr;

always @(posedge clk or negedge reset_n) begin
	if(!reset_n) begin
		fst       <= F_IDLE;
		w_turn    <= 0;
		b_addr    <= 0;
		b_left    <= 0;
		b_size    <= 0;
		b_burst   <= 0;
		b_len     <= 0;
		acc_wdata <= 0;
		acc_wstrb <= 0;
		s_bid     <= 0;
		s_rid     <= 0;
		s_rdata   <= 0;
	end
	else begin
		case(fst)
			F_IDLE:
				if(take_ar) begin
					s_rid   <= s_arid;
					b_addr  <= s_araddr;
					b_len   <= s_arlen;
					b_left  <= s_arlen;
					b_size  <= s_arsize;
					b_burst <= s_arburst;
					w_turn  <= 1;
					fst     <= F_RACC;
				end
				else if(take_aw) begin
					s_bid   <= s_awid;
					b_addr  <= s_awaddr;
					b_len   <= s_awlen;
					b_left  <= s_awlen;
					b_size  <= s_awsize;
					b_burst <= s_awburst;
					w_turn  <= 0;
					fst     <= F_WDATA;
				end

			F_RACC:  fst <= F_RWAIT;

			F_RWAIT:
				if(acc_done) begin
					s_rdata <= acc_rdata;
					fst     <= F_RDATA;
				end

			F_RDATA:
				if(s_rready) begin
					if(b_left == 0) fst <= F_IDLE;
					else begin
						b_left <= b_left - 1'd1;
						b_addr <= b_next;
						fst    <= F_RACC;
					end
				end

			F_WDATA:
				if(s_wvalid) begin
					acc_wdata <= s_wdata;
					acc_wstrb <= s_wstrb;
					fst       <= F_WACC;
				end

			F_WACC:  fst <= F_WWAIT;

			F_WWAIT:
				if(acc_done) begin
					// the master marks the last beat with WLAST; the count is the slave's own check
					if(b_left == 0) fst <= F_BRESP;
					else begin
						b_left <= b_left - 1'd1;
						b_addr <= b_next;
						fst    <= F_WDATA;
					end
				end

			F_BRESP:
				if(s_bready) fst <= F_IDLE;
		endcase
	end
end

/////////////////////////   register back end   /////////////////////////

// one access at a time: b_addr is steady from the strobe until acc_done
wire        a_win  = LP4B_WIN_EN && (b_addr[28:26] == 3'b001);         // 0x0400_0000..0x07FF_FFFF
wire        a_page = (b_addr[28:12] == 17'h00010);                     // 0x0001_0000..0x0001_0FFF
wire  [6:0] a_blk  = b_addr[11:5];                                      // 32-byte slots
wire  [2:0] a_wrd  = b_addr[4:2];

wire sel_sysid = a_page && (a_blk == 7'd0);                             // 0x1_0000
wire sel_pio   = a_page && (a_blk == 7'd3);                             // 0x1_0060 (buttons), 0x1_0070 (switches)
wire sel_led   = a_page && (a_blk == 7'd4);                             // 0x1_0080
wire sel_mbox  = a_page && (a_blk == 7'd8);                             // 0x1_0100
wire sel_fbcfg = a_page && (a_blk == 7'd16);                            // 0x1_0200
wire sel_uart  = a_page && (a_blk == 7'd24);                            // 0x1_0300
wire sel_alsa  = a_page && (a_blk == 7'd32) && ALSA_EN;                 // 0x1_0400
wire sel_lp4b  = a_page && (a_blk == 7'd33) && LP4B_WIN_EN;             // 0x1_0420
wire sel_fan   = a_page && (a_blk[6:2] == 5'd9) && FAN_EN;              // 0x1_0480..0x1_04FF (four slots)
wire  [4:0] a_fw = b_addr[6:2];                                         // the I2C block's word

wire [31:0] mbox_magic  = {24'h5CA623, MBOX_CORE_TYPE};
wire [31:0] fbcfg_magic = {24'h5CA623, FBCFG_CORE_TYPE};

// a byte-strobed update of a 32-bit register
function [31:0] wmask;
	input [31:0] cur, val;
	input  [3:0] be;
	integer i;
	begin
		for(i = 0; i < 4; i = i + 1) wmask[i*8 +: 8] = be[i] ? val[i*8 +: 8] : cur[i*8 +: 8];
	end
endfunction

reg   [2:0] led_r;
reg  [31:0] alsa_addr, alsa_len, alsa_wptr;
reg  [31:0] loc_rdata;                                // every local block's read, registered on its strobe
reg         loc_done;
reg         loc_uart;                                 // the access in flight was the UART's
// the board I2C services' HPS side: the framework's de25_board_i2c_lw (below), reads answered by its rdone
wire [31:0] fan_rdata;
wire        fan_rdone;

assign led_out = led_r;

always @(posedge clk or negedge reset_n) begin
	if(!reset_n) begin
		mailbox_gp_out <= 0;
		fbcfg_gp_out   <= 0;
		led_r          <= 0;
		alsa_addr      <= 0;
		alsa_len       <= 0;
		alsa_wptr      <= 0;
		alsa_info      <= 0;
		loc_rdata      <= 0;
		loc_done       <= 0;
		loc_uart       <= 0;
	end
	else begin
		loc_done <= (acc_rd | acc_wr) & ~a_win & ~(acc_rd & sel_fan);
		loc_uart <= sel_uart;

		if(acc_wr) begin
			if(sel_led  && a_wrd == 0 && acc_wstrb[0]) led_r <= acc_wdata[2:0];
			if(sel_mbox && a_wrd == 0) mailbox_gp_out <= wmask(mailbox_gp_out, acc_wdata, acc_wstrb);
			if(sel_fbcfg && a_wrd == 0) fbcfg_gp_out  <= wmask(fbcfg_gp_out, acc_wdata, acc_wstrb);
			if(sel_alsa) begin
				case(a_wrd)
					0: alsa_addr <= wmask(alsa_addr, acc_wdata, acc_wstrb);
					1: alsa_len  <= wmask(alsa_len,  acc_wdata, acc_wstrb);
					2: begin
							alsa_wptr <= wmask(alsa_wptr, acc_wdata, acc_wstrb);
							alsa_info <= {acc_wdata[18:3], alsa_len[18:3], alsa_addr[31:3]};
						end
					default:;
				endcase
			end
		end

		if(acc_rd) begin
			loc_rdata <= 0;
			if(sel_sysid && a_wrd == 0) loc_rdata <= SYSID;
			if(sel_pio   && a_wrd == 0) loc_rdata <= {28'd0, button_in};
			if(sel_pio   && a_wrd == 4) loc_rdata <= {28'd0, dipsw_in};
			if(sel_led   && a_wrd == 0) loc_rdata <= {29'd0, led_r};
			if(sel_mbox) begin
				case(a_wrd)
					0: loc_rdata <= mailbox_gp_out;
					1: loc_rdata <= mailbox_gp_out[31] ? mailbox_gp_in : mbox_magic;
					7: loc_rdata <= mbox_magic;
					default:;
				endcase
			end
			if(sel_fbcfg) begin
				case(a_wrd)
					0: loc_rdata <= fbcfg_gp_out;
					1: loc_rdata <= fbcfg_gp_out[31] ? fbcfg_gp_in : fbcfg_magic;
					7: loc_rdata <= fbcfg_magic;
					default:;
				endcase
			end
			if(sel_alsa) begin
				case(a_wrd)
					0: loc_rdata <= alsa_addr;
					1: loc_rdata <= alsa_len;
					2: loc_rdata <= alsa_wptr;
					3: loc_rdata <= alsa_status;
					4: loc_rdata <= 32'h414C5341;          // 'ALSA'
					default:;
				endcase
			end
			if(sel_lp4b) begin
				case(a_wrd)
					0: loc_rdata <= 32'h4C503442;          // 'LP4B'
					2: loc_rdata <= lp4b_base;
					1, 3, 4: loc_rdata <= 32'd0;
					default:;
				endcase
			end
		end
	end
end

// the Amiga UART: its read data is registered one clock after the strobe, as loc_rdata is
wire [31:0] uart_rdata;

de25_uart16550 uart
(
	.clk      (clk),
	.reset_n  (reset_n),
	.address  (a_wrd),
	.read     (acc_rd & sel_uart),
	.write    (acc_wr & sel_uart),
	.writedata(acc_wdata),
	.readdata (uart_rdata),
	.txd      (uart_txd),
	.rxd      (uart_rxd),
	.rts_n    (uart_rts_n),
	.dtr_n    (uart_dtr_n),
	.cts_n    (uart_cts_n),
	.dsr_n    (uart_dsr_n),
	.dcd_n    (uart_dcd_n),
	.ri_n     (1'b1),
	.irq      (uart_irq)
);

// the LPDDR4B window: the strobe goes out, the answer comes when the memory has it
assign win_read  = acc_rd & a_win;
assign win_write = acc_wr & a_win;
assign win_addr  = b_addr[25:2];
assign win_wdata = acc_wdata;
assign win_wstrb = acc_wstrb;

// the board I2C services: the framework's slot, its reads answered by its rdone
de25_board_i2c_lw board_i2c_lw
(
	.clk        (clk),
	.reset_n    (reset_n),
	.rd         (acc_rd & sel_fan),
	.wr         (acc_wr & sel_fan),
	.word       (a_fw),
	.wdata      (acc_wdata),
	.wstrb      (acc_wstrb),
	.rdata      (fan_rdata),
	.rdone      (fan_rdone),
	.fan_dump   (fan_dump),
	.fan_status (fan_status),
	.pt_req_tgl (pt_req_tgl),
	.pt_cmd     (pt_cmd),
	.pt_done_tgl(pt_done_tgl),
	.pt_result  (pt_result),
	.wd_cfg     (wd_cfg),
	.wd_kick_tgl(wd_kick_tgl),
	.wd_act0    (wd_act0),
	.wd_act1    (wd_act1),
	.wd_act2    (wd_act2)
);

assign acc_done  = loc_done | (a_win & win_done) | fan_rdone;
assign acc_rdata = a_win ? win_rdata : fan_rdone ? fan_rdata : loc_uart ? uart_rdata : loc_rdata;

endmodule
