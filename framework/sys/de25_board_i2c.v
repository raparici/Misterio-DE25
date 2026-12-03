//============================================================================
//  de25_board_i2c.v -- the DE25-Nano's FPGA-side board I2C master: the ADV7513 HDMI transmitter's set-up and the
//  board fan controller's (TI AMC6821) services, one machine on the one bus.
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
//  Framework file (sys/): every DE25 core instances it in place of an HDMI-only I2C set-up, and serves its HPS side
//  with de25_board_i2c_lw (LW 0x1_0480, inside the core's LW register block).
//----------------------------------------------------------------------------
//  WHY IN THE FABRIC. On the DE25-Nano the ADV7513's I2C pins reach the FPGA only (the HPS's i2c buses do not see
//  the chip), so the core writes the chip's registers itself. The chip has no reset pin the FPGA can drive: a warm
//  reboot leaves it as the last bitstream left it.
//
//  WHAT IT DOES, in order, after the system reset:
//   1. waits SETTLE_MS for the chip's own power-on;
//   2. frees the bus: if SDA is held low (a transaction cut by a reconfiguration), clocks SCL up to 9 times
//      until it is released, then sends a STOP (NXP UM10204 3.1.16);
//   3. writes 0x41 = 0x50 (the transmitter powered down) and waits PWRDN_MS: a software power cycle, so a warm
//      reboot restarts the transmitter as a cold one would;
//   4. writes the register table below, one 3-byte write each to slave address 0x72 (0x39 << 1). A register
//      that NACKs is retried up to RETRY_MAX times; a register that never ACKs aborts the pass: the bus idles
//      for BACKOFF_MS and the whole sequence restarts from step 3. READY only after a clean pass.
//   5. while READY, each interrupt from the chip (HDMI_TX_INT low: hot plug, monitor sense) writes only
//      0x96 = 0xFF, clearing the pending interrupts. The table sets "HPD always high" (0xD6), as upstream MiSTer
//      does, so the transmitter keeps its set-up through an unplug and is never re-programmed on an interrupt.
//  The register values are the ADV7513 Programming Guide's required settings plus this design's formats: RGB 4:4:4
//  24-bit with separate syncs, no colour-space conversion, HDMI mode, an AVI infoframe saying RGB; 16-bit I2S audio
//  at 48 kHz with N = 6144.
//
//  Timing: everything runs on iCLK (50 MHz) with a clock enable; SCL is CLK_HZ / (4 * QUARTER) (10 kHz by default),
//  driven push-pull (the ADV7513 never stretches the clock); SDA is open-drain.
//
//  THE BOARD I2C SERVICES (FAN_EN = 1). The board's fan controller, a TI AMC6821, sits on this same bus at 7-bit
//  address 0x2E (DE25-Nano user manual Figure 3-13: FAN_I2C branches off HDMI_I2C). Only the fabric can reach that
//  bus, so this machine is the board's ONE I2C master and serves, one transaction at a time and in this priority
//  (no multi-master arbitration exists to get wrong):
//   1. the ADV7513 set-up and its interrupt clear (above);
//   2. the watchdog's action: when armed (wd_cfg[31]) and not kicked (wd_kick_tgl) for wd_cfg[15:0] seconds, it
//      performs, by itself, the up-to-three write-bytes wd_act0..2 ({valid[24], address[22:16], register[15:8],
//      value[7:0]}) and latches "fired" until the next kick -- the fan's fail-safe when Main is gone;
//   3. the passthrough: one SMBus byte operation per HPS command (pt_req_tgl / pt_cmd {read[30], address[22:16],
//      register[15:8], data[7:0]}): a write is a "write byte", a read a "send byte" (the register pointer) then a
//      "receive byte" (datasheet SBAS386C Figures 3-5). Address 0x39 (the ADV7513, owned by step 1) and 0x00 (the
//      general call) are REFUSED: the command completes at once with "refused", nothing on the bus;
//   4. the mirror: every FAN_PERIOD_MS, the AMC6821's registers 0x00..0x3F read the same way and published at once
//      on fan_dump with a pass counter. A higher-priority job suspends a pass between two transactions; the pass
//      resumes where it stopped. Reading the two status registers clears their latched flags (datasheet).
//  The HPS side is de25_board_i2c_lw: pt_cmd and wd_* are held steady there while they matter, and the request /
//  kick / done toggles cross through two flip-flops.
//============================================================================

module de25_board_i2c
#(
	parameter CLK_HZ        = 50000000,
	parameter SCL_HZ        = 10000,
	parameter SETTLE_MS     = 800,
	parameter PWRDN_MS      = 50,
	parameter BACKOFF_MS    = 200,
	parameter RETRY_MAX     = 200,
	parameter FAN_EN        = 1,
	parameter [6:0] FAN_ADDR = 7'h2E,
	parameter FAN_PERIOD_MS = 1000
)
(
	input            iCLK,
	input            iRST_N,
	output           I2C_SCLK,
	inout            I2C_SDAT,
	input            HDMI_TX_INT,      // active low
	input            FAN_ALERT_N,      // the board's FAN_ALERT_n (also LED D16), asynchronous
	output reg [511:0] fan_dump,       // AMC6821 registers 0x00..0x3F, register r at bits [8r+7:8r]
	output     [31:0] fan_status,      // {passes, aborts, 4'd0, wd fired, wd armed, 2'd0, alert, alert seen, ok, busy, READY, 3'd0}
	input            pt_req_tgl,       // passthrough request (toggle, HPS clock domain)
	input     [31:0] pt_cmd,           // steady while a request is pending
	output reg       pt_done_tgl,      // toggles when a request is done
	output reg [9:0] pt_result,        // {refused, nack, data}
	input     [31:0] wd_cfg,           // {arm, 15'd0, timeout in seconds}: steady except when the HPS rewrites it
	input            wd_kick_tgl,
	input     [24:0] wd_act0, wd_act1, wd_act2,
	output reg       READY
);

localparam QUARTER  = CLK_HZ / (4 * SCL_HZ);           // iCLK cycles per quarter SCL period
localparam MS_TICKS = CLK_HZ / 1000;

// ---- the register table: {register, value} ----
localparam NREG = 36;
function [15:0] reg_entry;
	input [5:0] i;
	case(i)
		0:  reg_entry = 16'h4150;   // power down (the software power cycle; held PWRDN_MS)
		1:  reg_entry = 16'h9803;   // fixed register: 0x03
		2:  reg_entry = 16'hD6C0;   // HPD control: HPD always high
		3:  reg_entry = 16'h0100;   // audio N = 6144 (0x001800): N[19:16]
		4:  reg_entry = 16'h0218;   //   N[15:8]
		5:  reg_entry = 16'h0300;   //   N[7:0]
		6:  reg_entry = 16'h0B2E;   // MCLK active
		7:  reg_entry = 16'h0CBC;   // I2S, standard format, I2S0 enabled
		8:  reg_entry = 16'h1472;   // audio word length 16 bit; channel status
		9:  reg_entry = 16'h1520;   // input 4:4:4 with separate syncs; audio 48 kHz
		10: reg_entry = 16'h1630;   // output 4:4:4, 8 bits a colour
		11: reg_entry = 16'h1846;   // colour-space converter off
		12: reg_entry = 16'h4080;   // general control packet enabled
		13: reg_entry = 16'h4110;   // power up
		14: reg_entry = 16'h49A8;   // dither / truncation
		15: reg_entry = 16'h5510;   // AVI infoframe: RGB
		16: reg_entry = 16'h5608;   // AVI infoframe: active format aspect = picture
		17: reg_entry = 16'h96F6;   // clear the interrupts
		18: reg_entry = 16'h7307;   // audio infoframe: channel count
		19: reg_entry = 16'h761F;   // audio infoframe: speaker allocation
		20: reg_entry = 16'h9803;   // fixed register: 0x03
		21: reg_entry = 16'h9902;   // fixed register: 0x02
		22: reg_entry = 16'h9AE0;   // fixed register: 0xE0
		23: reg_entry = 16'h9C30;   // fixed register: 0x30 (PLL filter)
		24: reg_entry = 16'h9D61;   // input clock divider: none
		25: reg_entry = 16'hA2A4;   // fixed register: 0xA4
		26: reg_entry = 16'hA3A4;   // fixed register: 0xA4
		27: reg_entry = 16'hA504;   // fixed register: 0x04
		28: reg_entry = 16'hAB40;   // fixed register: 0x40
		29: reg_entry = 16'hAF16;   // HDMI mode (not DVI)
		30: reg_entry = 16'hBA60;   // input clock delay: none
		31: reg_entry = 16'hD1FF;   // fixed register: 0xFF
		32: reg_entry = 16'hDE10;   // fixed register: 0x10
		33: reg_entry = 16'hE460;   // fixed register: 0x60
		34: reg_entry = 16'hFA7D;   // number of phase checks
		35: reg_entry = 16'h96FF;   // clear every pending interrupt (the entry an interrupt runs)
		default: reg_entry = 16'h9803;
	endcase
endfunction

// ---- state, declared before every use (Quartus Pro: a net used before its declaration gets no driver) ----
localparam [3:0] S_SETTLE = 0, S_RECOVER = 1, S_WRITE = 2, S_WAIT = 3, S_NEXT = 4, S_PWRDN = 5, S_BACKOFF = 6,
                 S_READY = 7, S_FSEND = 8, S_FSWAIT = 9, S_FRECV = 10, S_FRWAIT = 11, S_XSEND = 12, S_XWAIT = 13,
                 S_XRECV = 14, S_XRWAIT = 15;
reg  [3:0]  st;
reg  [5:0]  idx;
reg  [31:0] tcnt;                     // a millisecond-range timer in iCLK cycles
reg  [11:0] retries;
reg         rec_active, rec_scl, rec_sda_low;   // bus recovery drives the pins while rec_active
reg  [3:0]  rec_n;                    // recovery: SCL pulses given
reg  [2:0]  rec_ph;
reg  [1:0]  int_s;                    // HDMI_TX_INT synchronised
wire [15:0] cur_entry = reg_entry(idx);

// the board services' state (FAN_EN)
reg  [1:0]  wmode;                    // 0 = ADV7513 table write, 1 = send byte, 2 = receive byte, 3 = write byte
reg  [6:0]  t_addr;                   // modes 1-3: the slave, register and value
reg  [7:0]  t_reg, t_data;
reg  [7:0]  rbyte;                    // the byte a receive-byte transaction read
reg  [5:0]  freg;                     // the mirror's register
reg  [31:0] ftcnt;                    // the mirror's period timer
reg  [511:0] fwork;                   // the pass being read (published to fan_dump at its end)
reg  [7:0]  fseq, fabort;
reg         fok, fbusy, falert_seen;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg  [2:0]  falert_s;                 // FAN_ALERT_N synchronised (the attribute: Quartus's metastability report sees these chains)
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg  [2:0]  ptreq_s;                  // pt_req_tgl synchronised (+ the previous sample)
reg         pt_ack;                   // the request toggle value last served
reg         pt_rd;                    // the job in flight: a passthrough read (1) or write (0)
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg  [2:0]  wdkick_s;
(* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED" *) reg  [1:0]  wdarm_s;
reg  [15:0] wd_ms;                    // milliseconds since the last kick, then seconds:
reg  [15:0] wd_sec;
reg         wd_pend, wd_fired;
reg  [1:0]  wd_i;                     // the action entry being written
reg  [15:0] mscnt;                    // a free-running millisecond tick
wire        tcnt_ms = (mscnt == MS_TICKS - 1);
always @(posedge iCLK or negedge iRST_N) begin
	if(!iRST_N) mscnt <= 0;
	else        mscnt <= tcnt_ms ? 16'd0 : mscnt + 16'd1;
end
wire        pt_pend = FAN_EN && (ptreq_s[2] != pt_ack);
wire [24:0] wd_act = (wd_i == 2'd0) ? wd_act0 : (wd_i == 2'd1) ? wd_act1 : wd_act2;
wire        refused_addr = (pt_cmd[22:16] == 7'h39) || (pt_cmd[22:16] == 7'h00);
wire        job_pend = !int_s[1] || wd_pend || pt_pend;   // anything that outranks the mirror
assign fan_status = {fseq, fabort, 4'd0, wd_fired, wdarm_s[1], 2'd0, falert_s[2], falert_seen, fok, fbusy, READY, 3'd0};

// ---- the bit engine: one quarter-period tick, open-drain SDA, push-pull SCL ----
reg  [15:0] qcnt;
wire        qtick = (qcnt == QUARTER - 1);
always @(posedge iCLK or negedge iRST_N) begin
	if(!iRST_N) qcnt <= 0;
	else        qcnt <= qtick ? 16'd0 : qcnt + 16'd1;
end

reg         scl;
reg         sda_low;
assign I2C_SCLK = scl;
assign I2C_SDAT = sda_low ? 1'b0 : 1'bz;
reg  [1:0]  sda_s;                    // SDA synchronised
always @(posedge iCLK) sda_s <= {sda_s[0], I2C_SDAT};
wire        sda_in = sda_s[1];

// one transaction: the ADV7513's {0x72, register, value}; a write byte {address<<1, register, value}; a send byte
// {address<<1, register}; a receive byte {address<<1 | 1, then 8 bits read, master NACK}
localparam [3:0] W_IDLE = 0, W_START = 1, W_BIT = 2, W_ACK = 3, W_STOP = 4, W_DONE = 5, W_RBIT = 6, W_MACK = 7;
reg  [3:0]  wst;
reg  [1:0]  ph;                       // quarter phase within a bit
reg  [23:0] wsh;                      // the bytes, MSB first
reg  [2:0]  bitn;
reg  [1:0]  byten;
reg         wnack;                    // some byte was not acknowledged
reg         wgo;                      // request (level, from the sequencer)
reg         wbusy;
reg         wend;                     // one tick at the end of a transaction

always @(posedge iCLK or negedge iRST_N) begin
	if(!iRST_N) begin
		wst <= W_IDLE; ph <= 0; wsh <= 0; bitn <= 0; byten <= 0; wnack <= 0; wbusy <= 0; wend <= 0;
		scl <= 1'b1; sda_low <= 1'b0; rbyte <= 0;
	end
	else begin
		wend <= 0;
		if(rec_active) begin
			scl     <= rec_scl;
			sda_low <= rec_sda_low;
		end
		else if(qtick) begin
			case(wst)
				W_IDLE:
					if(wgo && !wbusy) begin
						wbusy <= 1; wnack <= 0; byten <= 0; bitn <= 7; ph <= 0;
						case(wmode)
							2'd1:    wsh <= {t_addr, 1'b0, t_reg, 8'h00};
							2'd2:    wsh <= {t_addr, 1'b1, 16'h0000};
							2'd3:    wsh <= {t_addr, 1'b0, t_reg, t_data};
							default: wsh <= {8'h72, cur_entry};
						endcase
						wst   <= W_START;
					end
				W_START: begin                                    // SCL high, SDA falls, then SCL low
						case(ph)
							0: begin scl <= 1'b1; sda_low <= 1'b0; end
							1: sda_low <= 1'b1;                       // START
							2: scl <= 1'b0;
							3: wst <= W_BIT;
						endcase
						ph <= ph + 2'd1;
					end
				W_BIT: begin
						case(ph)
							0: sda_low <= ~wsh[23];                    // data while SCL low
							1: scl <= 1'b1;
							2: ;                                       // SCL high
							3: begin
									scl <= 1'b0;
									wsh <= {wsh[22:0], 1'b0};
									if(bitn == 0) wst <= W_ACK;
									bitn <= bitn - 3'd1;
								end
						endcase
						ph <= ph + 2'd1;
					end
				W_ACK: begin
						case(ph)
							0: sda_low <= 1'b0;                        // release SDA for the slave's ACK
							1: scl <= 1'b1;
							2: if(sda_in) wnack <= 1'b1;               // sampled while SCL is high
							3: begin
									scl <= 1'b0;
									bitn <= 7;
									if(wmode == 2'd2) wst <= W_RBIT;                           // address done: read
									else if(byten == (wmode == 2'd1 ? 2'd1 : 2'd2)) wst <= W_STOP;
									else begin byten <= byten + 2'd1; wst <= W_BIT; end
								end
						endcase
						ph <= ph + 2'd1;
					end
				W_RBIT: begin                                     // the slave drives SDA; sample while SCL is high
						case(ph)
							0: sda_low <= 1'b0;
							1: scl <= 1'b1;
							2: rbyte <= {rbyte[6:0], sda_in};
							3: begin
									scl <= 1'b0;
									if(bitn == 0) wst <= W_MACK;
									bitn <= bitn - 3'd1;
								end
						endcase
						ph <= ph + 2'd1;
					end
				W_MACK: begin                                     // master NACK (SDA released): the last byte
						case(ph)
							0: sda_low <= 1'b0;
							1: scl <= 1'b1;
							2: ;
							3: begin scl <= 1'b0; wst <= W_STOP; end
						endcase
						ph <= ph + 2'd1;
					end
				W_STOP: begin                                     // SDA low, SCL high, SDA rises
						case(ph)
							0: sda_low <= 1'b1;
							1: scl <= 1'b1;
							2: sda_low <= 1'b0;                        // STOP
							3: wst <= W_DONE;
						endcase
						ph <= ph + 2'd1;
					end
				W_DONE: begin wbusy <= 0; wend <= 1; wst <= W_IDLE; end
				default: wst <= W_IDLE;
			endcase
		end
	end
end


// ---- the sequencer ----

always @(posedge iCLK) int_s <= {int_s[0], HDMI_TX_INT};
always @(posedge iCLK) falert_s <= {falert_s[1:0], FAN_ALERT_N};
always @(posedge iCLK) ptreq_s <= {ptreq_s[1:0], pt_req_tgl};
always @(posedge iCLK) wdkick_s <= {wdkick_s[1:0], wd_kick_tgl};
always @(posedge iCLK) wdarm_s <= {wdarm_s[0], wd_cfg[31]};

// the watchdog's clock: milliseconds and seconds since the last kick, counted only while armed and not fired
always @(posedge iCLK or negedge iRST_N) begin
	if(!iRST_N) begin wd_ms <= 0; wd_sec <= 0; end
	else if(!FAN_EN || !wdarm_s[1] || wd_fired || wd_pend || (wdkick_s[2] != wdkick_s[1])) begin wd_ms <= 0; wd_sec <= 0; end
	else if(wd_ms >= 16'd999 && tcnt_ms) begin wd_ms <= 0; if(wd_sec != 16'hFFFF) wd_sec <= wd_sec + 16'd1; end
	else if(tcnt_ms) wd_ms <= wd_ms + 16'd1;
end

always @(posedge iCLK or negedge iRST_N) begin
	if(!iRST_N) begin
		st <= S_SETTLE; idx <= 0; tcnt <= 0; retries <= 0; READY <= 0; wgo <= 0;
		rec_active <= 0; rec_scl <= 1'b1; rec_sda_low <= 1'b0; rec_n <= 0; rec_ph <= 0;
		wmode <= 0; t_addr <= 0; t_reg <= 0; t_data <= 0; freg <= 0; ftcnt <= 0; fwork <= 0; fan_dump <= 0;
		fseq <= 0; fabort <= 0; fok <= 0; fbusy <= 0; falert_seen <= 0;
		pt_ack <= 0; pt_rd <= 0; pt_done_tgl <= 0; pt_result <= 0; wd_pend <= 0; wd_fired <= 0; wd_i <= 0;
	end
	else begin
		if(!falert_s[2]) falert_seen <= 1'b1;
		if(FAN_EN && st == S_READY && ftcnt < FAN_PERIOD_MS * MS_TICKS) ftcnt <= ftcnt + 1;
		// the watchdog: a kick clears "fired"; disarming clears both; expiry raises the action
		if(!FAN_EN || !wdarm_s[1]) begin wd_pend <= 0; wd_fired <= 0; end
		else if(wdkick_s[2] != wdkick_s[1]) wd_fired <= 0;
		else if(!wd_pend && !wd_fired && wd_cfg[15:0] != 16'd0 && wd_sec >= wd_cfg[15:0]) begin wd_pend <= 1; wd_i <= 0; end
		case(st)
			S_SETTLE: begin
					READY <= 0;
					if(tcnt >= SETTLE_MS * MS_TICKS) begin tcnt <= 0; st <= S_RECOVER; rec_active <= 1; rec_ph <= 0; rec_n <= 0; end
					else tcnt <= tcnt + 1;
				end
			S_RECOVER: if(qtick) begin
					// SCL high for a full quarter, then look at SDA: released -> STOP; held -> one more SCL pulse
					case(rec_ph)
						0: begin rec_scl <= 1'b1; rec_sda_low <= 1'b0; rec_ph <= 1; end
						1: rec_ph <= 2;
						2: if(sda_in || rec_n == 9) rec_ph <= 4;
						   else begin rec_scl <= 1'b0; rec_ph <= 3; end
						3: begin rec_scl <= 1'b1; rec_n <= rec_n + 4'd1; rec_ph <= 1; end
						4: begin rec_scl <= 1'b0; rec_ph <= 5; end
						5: begin rec_sda_low <= 1'b1; rec_ph <= 6; end
						6: begin rec_scl <= 1'b1; rec_ph <= 7; end
						7: begin rec_sda_low <= 1'b0; rec_active <= 0; idx <= 0; st <= S_WRITE; end
					endcase
				end
			S_WRITE: begin wmode <= 2'd0; wgo <= 1; st <= S_WAIT; end
			S_WAIT: begin
					if(wbusy) wgo <= 0;
					if(wend) begin
						if(!wnack) begin retries <= 0; st <= S_NEXT; end
						else if(retries >= RETRY_MAX) begin retries <= 0; tcnt <= 0; st <= S_BACKOFF; end
						else begin retries <= retries + 12'd1; st <= S_WRITE; end
					end
				end
			S_NEXT: begin
					if(READY) st <= S_READY;                            // the interrupt's single write is done
					else if(idx == 0) begin tcnt <= 0; idx <= 1; st <= S_PWRDN; end
					else if(idx == NREG - 1) begin READY <= 1; st <= S_READY; end
					else begin idx <= idx + 6'd1; st <= S_WRITE; end
				end
			S_PWRDN: begin
					if(tcnt >= PWRDN_MS * MS_TICKS) begin tcnt <= 0; st <= S_WRITE; end
					else tcnt <= tcnt + 1;
				end
			S_BACKOFF: begin
					READY <= 0;
					if(tcnt >= BACKOFF_MS * MS_TICKS) begin
						tcnt <= 0; idx <= 0; st <= S_WRITE;
					end
					else tcnt <= tcnt + 1;
				end
			S_READY: begin
					if(!int_s[1]) begin
						idx <= NREG - 1; st <= S_WRITE;                  // only the interrupt clear
					end
					else if(wd_pend) begin                               // 2. the watchdog's action, entry wd_i
						if(wd_i == 2'd3) begin wd_pend <= 0; wd_fired <= 1; end
						else if(!wd_act[24] || wd_act[22:16] == 7'h39 || wd_act[22:16] == 7'h00) wd_i <= wd_i + 2'd1;
						else begin
							t_addr <= wd_act[22:16]; t_reg <= wd_act[15:8]; t_data <= wd_act[7:0];
							pt_rd <= 0; st <= S_XSEND;
						end
					end
					else if(pt_pend) begin                               // 3. the passthrough
						if(refused_addr) begin
							pt_result <= {2'b10, 8'h00}; pt_ack <= ptreq_s[2]; pt_done_tgl <= ~pt_done_tgl;
						end
						else begin
							t_addr <= pt_cmd[22:16]; t_reg <= pt_cmd[15:8]; t_data <= pt_cmd[7:0];
							pt_rd <= pt_cmd[30]; st <= S_XSEND;
						end
					end
					else if(fbusy) begin                                 // 4. resume a suspended mirror pass
						t_addr <= FAN_ADDR; t_reg <= {2'b00, freg}; st <= S_FSEND;
					end
					else if(FAN_EN && ftcnt >= FAN_PERIOD_MS * MS_TICKS) begin
						ftcnt <= 0; freg <= 0; fbusy <= 1; t_addr <= FAN_ADDR; t_reg <= 8'h00; st <= S_FSEND;
					end
				end
			// the mirror: per register a send byte then a receive byte
			S_FSEND: begin wmode <= 2'd1; wgo <= 1; st <= S_FSWAIT; end
			S_FSWAIT: begin
					if(wbusy) wgo <= 0;
					if(wend) begin
						if(wnack) begin fok <= 0; fbusy <= 0; fabort <= fabort + 8'd1; st <= S_READY; end
						else st <= S_FRECV;
					end
				end
			S_FRECV: begin wmode <= 2'd2; wgo <= 1; st <= S_FRWAIT; end
			S_FRWAIT: begin
					if(wbusy) wgo <= 0;
					if(wend) begin
						if(wnack) begin fok <= 0; fbusy <= 0; fabort <= fabort + 8'd1; st <= S_READY; end
						else if(freg == 6'd63) begin
							fan_dump <= {rbyte, fwork[503:0]};               // the whole pass at once
							fseq <= fseq + 8'd1; fok <= 1; fbusy <= 0; st <= S_READY;
						end
						else begin
							fwork[freg*8 +: 8] <= rbyte;
							freg <= freg + 6'd1;
							if(job_pend) st <= S_READY;                      // suspended: S_READY resumes it
							else begin t_reg <= {2'b00, freg + 6'd1}; st <= S_FSEND; end
						end
					end
				end
			// a passthrough or watchdog job: a write byte, or a send byte + receive byte for a read
			S_XSEND: begin wmode <= pt_rd ? 2'd1 : 2'd3; wgo <= 1; st <= S_XWAIT; end
			S_XWAIT: begin
					if(wbusy) wgo <= 0;
					if(wend) begin
						if(pt_rd && !wnack) st <= S_XRECV;
						else begin
							if(wd_pend) wd_i <= wd_i + 2'd1;                 // a NACK cannot stall the watchdog
							else begin pt_result <= {1'b0, wnack, 8'h00}; pt_ack <= ptreq_s[2]; pt_done_tgl <= ~pt_done_tgl; end
							st <= S_READY;
						end
					end
				end
			S_XRECV: begin wmode <= 2'd2; wgo <= 1; st <= S_XRWAIT; end
			S_XRWAIT: begin
					if(wbusy) wgo <= 0;
					if(wend) begin
						pt_result <= {1'b0, wnack, rbyte}; pt_ack <= ptreq_s[2]; pt_done_tgl <= ~pt_done_tgl;
						st <= S_READY;
					end
				end
			default: st <= S_SETTLE;
		endcase
	end
end

endmodule
