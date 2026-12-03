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
//  de25_uart16550.sv — a compact 16550-compatible UART for the DE25 LW H2F window.
//
//  WHY A SOFT UART. On the DE10-Nano the core's UART pins reach the HPS UART1 through the fabric. On the DE25 routing an
//  HPS UART into the fabric changes the HPS IP and so the HPS IO hash; a 16550 register block behind the LW bridge
//  (de25_lw_regs.sv) needs no HPS, hash or kernel change and reaches Linux as `compatible = "ns16550a"`.
//
//  WHAT IT IS. The classic 8-register map (RBR/THR/DLL, IER/DLM, IIR/FCR, LCR, MCR, LSR, MSR,
//  SCR) with 128-byte RX and TX FIFOs, 16x oversampling receiver, programmable word length /
//  parity / stop bits, modem lines (RTS/DTR out, CTS/DSR/DCD/RI in) with delta bits, loopback,
//  and the four 16550 interrupt sources folded into `irq` (IIR priority RLS > RDA/timeout >
//  THRE > modem). Baud = clk / (16 * divisor), divisor = {DLM,DLL}, exactly what Linux computes
//  from the DT `clock-frequency`.
//
//  WHAT IT IS NOT. No DMA mode, no 5-bit 1.5-stop special case (treated as 2 stop bits), no
//  FIFO-disable mode (FCR[0]=0 still behaves as a 1-deep FIFO from the driver's point of view,
//  which is what every 8250 driver tolerates). Register accesses are single-cycle strobes; the
//  read side effects (RBR pop, IIR/THRE clear, LSR OE clear, MSR delta clear) happen on the
//  `read` strobe only, never on a mere address presentation: de25_lw_regs.sv pulses `read` for one cycle per access.
//
//  IRQ. `irq` is not wired to the HPS (the top's f2h_irq1_in carries the seam's interrupt); the Linux 8250 driver
//  polls a port that has no interrupt, which is adequate for PPP/console/MIDI rates.
//
//  Every register has an explicit reset (Agilex ignores power-up initializers).
//============================================================================
module de25_uart16550
#(
    parameter FIFO_AW = 7        // 2^7 = 128-byte FIFOs (the driver only assumes >= 16)
)
(
    input  wire        clk,
    input  wire        reset_n,

    // register interface (one strobe per access; readdata registered one clock later)
    input  wire [2:0]  address,
    input  wire        read,
    input  wire        write,
    input  wire [31:0] writedata,
    output reg  [31:0] readdata,

    // serial side
    output reg         txd,
    input  wire        rxd,
    output wire        rts_n,
    output wire        dtr_n,
    input  wire        cts_n,
    input  wire        dsr_n,
    input  wire        dcd_n,
    input  wire        ri_n,

    output wire        irq
);

    localparam FIFO_DEPTH = (1 << FIFO_AW);

    //------------------------------------------------------------------
    // Registers
    //------------------------------------------------------------------
    reg  [7:0] ier;          // [3:0] used
    reg  [7:0] lcr;
    reg  [7:0] mcr;          // [4:0] used
    reg  [7:0] scr;
    reg  [7:0] dll, dlm;
    reg  [1:0] fcr_trig;     // RX trigger level select
    wire       dlab = lcr[7];
    wire [15:0] divisor = {dlm, dll};

    //------------------------------------------------------------------
    // Baud generator: 16x tick every `divisor` clocks (divisor 0 = off)
    //------------------------------------------------------------------
    reg [15:0] baud_cnt;
    reg        tick16;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            baud_cnt <= 16'd0;
            tick16   <= 1'b0;
        end
        else begin
            tick16 <= 1'b0;
            if (divisor == 16'd0)
                baud_cnt <= 16'd0;
            else if (baud_cnt >= divisor - 16'd1) begin
                baud_cnt <= 16'd0;
                tick16   <= 1'b1;
            end
            else
                baud_cnt <= baud_cnt + 16'd1;
        end
    end

    //------------------------------------------------------------------
    // Line parameters
    //------------------------------------------------------------------
    wire [3:0] nbits    = 4'd5 + {2'b00, lcr[1:0]};   // 5..8 data bits
    wire       par_en   = lcr[3];
    wire       par_even = lcr[4];
    wire       par_stick= lcr[5];
    wire       stop2    = lcr[2];
    wire       brk_ctl  = lcr[6];
    wire       loop     = mcr[4];

    //------------------------------------------------------------------
    // TX FIFO + transmitter
    //------------------------------------------------------------------
    reg  [7:0]        txfifo [0:FIFO_DEPTH-1];
    reg  [FIFO_AW-1:0] tx_rd, tx_wr;
    reg  [FIFO_AW:0]   tx_cnt;
    wire               tx_empty = (tx_cnt == 0);
    wire               tx_full  = tx_cnt[FIFO_AW];

    wire thr_write = write && (address == 3'd0) && !dlab;
    wire fcr_write = write && (address == 3'd2);
    wire tx_clear  = fcr_write && writedata[2];

    reg  [3:0]  tx_state;     // 0 idle, 1 start, 2 data, 3 parity, 4 stop1, 5 stop2
    reg  [3:0]  tx_bit;
    reg  [3:0]  tx_tick;
    reg  [7:0]  tx_sh;
    reg         tx_par;
    reg         tx_pop;
    wire        tx_busy = (tx_state != 4'd0);
    reg         tx_out;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx_rd <= 0; tx_wr <= 0; tx_cnt <= 0;
        end
        else if (tx_clear) begin
            tx_rd <= 0; tx_wr <= 0; tx_cnt <= 0;
        end
        else begin
            if (thr_write && !tx_full) begin
                txfifo[tx_wr] <= writedata[7:0];
                tx_wr <= tx_wr + 1'b1;
            end
            if (tx_pop) tx_rd <= tx_rd + 1'b1;
            case ({thr_write && !tx_full, tx_pop})
                2'b10: tx_cnt <= tx_cnt + 1'b1;
                2'b01: tx_cnt <= tx_cnt - 1'b1;
                default: ;
            endcase
        end
    end

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx_state <= 4'd0; tx_bit <= 4'd0; tx_tick <= 4'd0; tx_sh <= 8'd0;
            tx_par <= 1'b0; tx_pop <= 1'b0; tx_out <= 1'b1;
        end
        else begin
            tx_pop <= 1'b0;
            case (tx_state)
            4'd0: begin
                tx_out <= 1'b1;
                if (!tx_empty && !tx_clear && divisor != 16'd0) begin
                    tx_sh    <= txfifo[tx_rd];
                    tx_pop   <= 1'b1;
                    tx_tick  <= 4'd0;
                    tx_state <= 4'd1;
                end
            end
            4'd1: begin                       // start bit
                tx_out <= 1'b0;
                tx_par <= ~par_even;          // seed: even parity = XOR of the bits, odd = its inverse
                if (tick16) begin
                    if (tx_tick == 4'd15) begin
                        tx_tick <= 4'd0; tx_bit <= 4'd0; tx_state <= 4'd2;
                    end
                    else tx_tick <= tx_tick + 1'b1;
                end
            end
            4'd2: begin                       // data bits, LSB first
                tx_out <= tx_sh[0];
                if (tick16) begin
                    if (tx_tick == 4'd15) begin
                        tx_tick <= 4'd0;
                        tx_par  <= tx_par ^ tx_sh[0];
                        tx_sh   <= {1'b0, tx_sh[7:1]};
                        if (tx_bit == nbits - 1) tx_state <= par_en ? 4'd3 : 4'd4;
                        tx_bit <= tx_bit + 1'b1;
                    end
                    else tx_tick <= tx_tick + 1'b1;
                end
            end
            4'd3: begin                       // parity bit
                tx_out <= par_stick ? ~par_even : tx_par;
                if (tick16) begin
                    if (tx_tick == 4'd15) begin tx_tick <= 4'd0; tx_state <= 4'd4; end
                    else tx_tick <= tx_tick + 1'b1;
                end
            end
            4'd4: begin                       // stop bit 1
                tx_out <= 1'b1;
                if (tick16) begin
                    if (tx_tick == 4'd15) begin tx_tick <= 4'd0; tx_state <= stop2 ? 4'd5 : 4'd0; end
                    else tx_tick <= tx_tick + 1'b1;
                end
            end
            4'd5: begin                       // stop bit 2
                tx_out <= 1'b1;
                if (tick16) begin
                    if (tx_tick == 4'd15) begin tx_tick <= 4'd0; tx_state <= 4'd0; end
                    else tx_tick <= tx_tick + 1'b1;
                end
            end
            default: tx_state <= 4'd0;
            endcase
        end
    end

    // line output: break forces low; loopback forces the pin high (data goes internally)
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) txd <= 1'b1;
        else          txd <= loop ? 1'b1 : (brk_ctl ? 1'b0 : tx_out);
    end
    wire tx_line_int = brk_ctl ? 1'b0 : tx_out;   // what the receiver sees in loopback

    //------------------------------------------------------------------
    // Receiver: 2-FF sync, start-bit qualification at mid-bit, 16x sampling
    //------------------------------------------------------------------
    reg  rx_s1, rx_s2;
    wire rx_in = loop ? tx_line_int : rx_s2;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin rx_s1 <= 1'b1; rx_s2 <= 1'b1; end
        else begin rx_s1 <= rxd; rx_s2 <= rx_s1; end
    end

    reg  [10:0]       rxfifo [0:FIFO_DEPTH-1];   // {BI, FE, PE, data[7:0]}
    reg  [FIFO_AW-1:0] rx_rd, rx_wr;
    reg  [FIFO_AW:0]   rx_cnt;
    wire               rx_empty = (rx_cnt == 0);
    wire               rx_full  = rx_cnt[FIFO_AW];
    wire rx_clear = fcr_write && writedata[1];
    wire rbr_read = read && (address == 3'd0) && !dlab;

    reg  [3:0] rx_state;      // 0 idle, 1 start, 2 data, 3 parity, 4 stop
    reg  [3:0] rx_tick;
    reg  [3:0] rx_bit;
    reg  [7:0] rx_sh;
    reg        rx_par;
    reg        rx_pe, rx_fe;
    reg        rx_push;
    reg  [10:0] rx_push_data;
    reg        ovr_err;       // sticky OE (cleared on LSR read)
    reg        rx_activity;   // pulses on every received char / RBR read (timeout timer)

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_state <= 4'd0; rx_tick <= 4'd0; rx_bit <= 4'd0; rx_sh <= 8'd0;
            rx_par <= 1'b0; rx_pe <= 1'b0; rx_fe <= 1'b0; rx_push <= 1'b0; rx_push_data <= 11'd0;
        end
        else begin
            rx_push <= 1'b0;
            case (rx_state)
            4'd0: begin
                if (!rx_in && divisor != 16'd0) begin rx_tick <= 4'd0; rx_state <= 4'd1; end
            end
            4'd1: begin                       // wait for mid start bit, confirm still low
                if (tick16) begin
                    if (rx_tick == 4'd7) begin
                        rx_tick <= 4'd0;
                        if (!rx_in) begin rx_bit <= 4'd0; rx_sh <= 8'd0; rx_par <= 1'b0; rx_state <= 4'd2; end
                        else rx_state <= 4'd0;   // glitch
                    end
                    else rx_tick <= rx_tick + 1'b1;
                end
            end
            4'd2: begin                       // data bits at mid-bit (16 ticks later)
                if (tick16) begin
                    if (rx_tick == 4'd15) begin
                        rx_tick <= 4'd0;
                        rx_sh   <= {rx_in, rx_sh[7:1]};
                        rx_par  <= rx_par ^ rx_in;
                        if (rx_bit == nbits - 1) rx_state <= par_en ? 4'd3 : 4'd4;
                        rx_bit <= rx_bit + 1'b1;
                    end
                    else rx_tick <= rx_tick + 1'b1;
                end
            end
            4'd3: begin                       // parity bit
                if (tick16) begin
                    if (rx_tick == 4'd15) begin
                        rx_tick <= 4'd0;
                        rx_pe   <= par_stick ? (rx_in != ~par_even) : (rx_in != (rx_par ^ ~par_even));
                        rx_state <= 4'd4;
                    end
                    else rx_tick <= rx_tick + 1'b1;
                end
            end
            4'd4: begin                       // first stop bit: sample, then push
                if (tick16) begin
                    if (rx_tick == 4'd15) begin
                        rx_tick <= 4'd0;
                        rx_fe   <= ~rx_in;
                        // right-align short words (5-7 bits) the way a 16550 does
                        rx_push_data <= { (~rx_in && (rx_sh >> (4'd8 - nbits)) == 8'd0),   // BI: all-zero + framing error
                                          ~rx_in,
                                          par_en & rx_pe,
                                          (rx_sh >> (4'd8 - nbits)) };
                        rx_push  <= 1'b1;
                        // a low stop bit (framing error / break): wait for the line to return
                        // to mark before re-arming start detection, so one break = one BI char
                        rx_state <= rx_in ? 4'd0 : 4'd5;
                    end
                    else rx_tick <= rx_tick + 1'b1;
                end
            end
            4'd5: if (rx_in) rx_state <= 4'd0;
            default: rx_state <= 4'd0;
            endcase
        end
    end

    wire lsr_read = read && (address == 3'd5);
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_rd <= 0; rx_wr <= 0; rx_cnt <= 0; ovr_err <= 1'b0; rx_activity <= 1'b0;
        end
        else begin
            rx_activity <= 1'b0;
            if (lsr_read) ovr_err <= 1'b0;
            if (rx_clear) begin
                rx_rd <= 0; rx_wr <= 0; rx_cnt <= 0;
            end
            else begin
                if (rx_push) begin
                    rx_activity <= 1'b1;
                    if (rx_full) ovr_err <= 1'b1;
                    else begin
                        rxfifo[rx_wr] <= rx_push_data;
                        rx_wr <= rx_wr + 1'b1;
                    end
                end
                if (rbr_read && !rx_empty) begin
                    rx_rd <= rx_rd + 1'b1;
                    rx_activity <= 1'b1;
                end
                case ({rx_push && !rx_full, rbr_read && !rx_empty})
                    2'b10: rx_cnt <= rx_cnt + 1'b1;
                    2'b01: rx_cnt <= rx_cnt - 1'b1;
                    default: ;
                endcase
            end
        end
    end

    wire [10:0] rx_head = rxfifo[rx_rd];

    //------------------------------------------------------------------
    // RX trigger level and character timeout (4 character times without activity)
    //------------------------------------------------------------------
    reg [FIFO_AW:0] rx_trig;
    always @(*) begin
        case (fcr_trig)
            2'd0: rx_trig = 1;
            2'd1: rx_trig = 4;
            2'd2: rx_trig = 8;
            default: rx_trig = 14;
        endcase
    end
    wire rx_at_trig = (rx_cnt >= rx_trig);

    reg [9:0] to_cnt;          // counts tick16: 4 chars * ~10 bits * 16 = 640
    reg       rx_timeout;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin to_cnt <= 10'd0; rx_timeout <= 1'b0; end
        else begin
            if (rx_empty || rx_activity) begin
                to_cnt <= 10'd0; rx_timeout <= 1'b0;
            end
            else if (tick16 && !rx_timeout) begin
                if (to_cnt == 10'd640) rx_timeout <= 1'b1;
                else to_cnt <= to_cnt + 1'b1;
            end
        end
    end

    //------------------------------------------------------------------
    // Modem status
    //------------------------------------------------------------------
    // the modem inputs come from the core's clock domain: 2-FF synchronisers before any
    // edge/delta detection (a metastable delta bit would raise a phantom modem interrupt)
    reg [1:0] cts_sync, dsr_sync, ri_sync, dcd_sync;
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            cts_sync <= 2'b11; dsr_sync <= 2'b11; ri_sync <= 2'b11; dcd_sync <= 2'b11;
        end
        else begin
            cts_sync <= {cts_sync[0], cts_n};
            dsr_sync <= {dsr_sync[0], dsr_n};
            ri_sync  <= {ri_sync[0],  ri_n};
            dcd_sync <= {dcd_sync[0], dcd_n};
        end
    end
    wire cts_now = loop ? mcr[1] : ~cts_sync[1];
    wire dsr_now = loop ? mcr[0] : ~dsr_sync[1];
    wire ri_now  = loop ? mcr[2] : ~ri_sync[1];
    wire dcd_now = loop ? mcr[3] : ~dcd_sync[1];
    reg  cts_q, dsr_q, ri_q, dcd_q;
    reg  dcts, ddsr, teri, ddcd;
    wire msr_read = read && (address == 3'd6);
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            cts_q <= 1'b0; dsr_q <= 1'b0; ri_q <= 1'b0; dcd_q <= 1'b0;
            dcts <= 1'b0; ddsr <= 1'b0; teri <= 1'b0; ddcd <= 1'b0;
        end
        else begin
            cts_q <= cts_now; dsr_q <= dsr_now; ri_q <= ri_now; dcd_q <= dcd_now;
            if (msr_read) begin dcts <= 1'b0; ddsr <= 1'b0; teri <= 1'b0; ddcd <= 1'b0; end
            if (cts_q != cts_now) dcts <= 1'b1;
            if (dsr_q != dsr_now) ddsr <= 1'b1;
            if (ri_q && !ri_now)  teri <= 1'b1;     // trailing edge of RI
            if (dcd_q != dcd_now) ddcd <= 1'b1;
        end
    end
    wire [7:0] msr = {dcd_now, ri_now, dsr_now, cts_now, ddcd, teri, ddsr, dcts};
    assign rts_n = loop ? 1'b1 : ~mcr[1];
    assign dtr_n = loop ? 1'b1 : ~mcr[0];

    //------------------------------------------------------------------
    // Line status
    //------------------------------------------------------------------
    wire tx_all_done = tx_empty && !tx_busy;
    wire [7:0] lsr = { 1'b0,                     // FIFO error summary (not tracked per FIFO)
                       tx_all_done,              // TEMT
                       tx_empty,                 // THRE
                       !rx_empty & rx_head[10],  // BI
                       !rx_empty & rx_head[9],   // FE
                       !rx_empty & rx_head[8],   // PE
                       ovr_err,                  // OE
                       !rx_empty };              // DR

    //------------------------------------------------------------------
    // Interrupts
    //------------------------------------------------------------------
    reg  thre_pend;             // set on TX-empty transition, cleared by IIR read (when shown) or THR write
    reg  tx_empty_q;
    wire iir_read = read && (address == 3'd2);
    wire rls_int  = ier[2] && !rx_empty && (rx_head[10] | rx_head[9] | rx_head[8] | ovr_err);
    wire rda_int  = ier[0] && (rx_at_trig || rx_timeout);
    wire thre_int = ier[1] && thre_pend;
    wire ms_int   = ier[3] && (dcts | ddsr | teri | ddcd);
    wire [3:0] iir_id = rls_int  ? 4'b0110 :
                        (ier[0] && rx_at_trig) ? 4'b0100 :
                        (ier[0] && rx_timeout) ? 4'b1100 :
                        thre_int ? 4'b0010 :
                        ms_int   ? 4'b0000 : 4'b0001;
    assign irq = rls_int | rda_int | thre_int | ms_int;

    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin thre_pend <= 1'b0; tx_empty_q <= 1'b1; end
        else begin
            tx_empty_q <= tx_empty;
            if (tx_empty && !tx_empty_q) thre_pend <= 1'b1;          // became empty
            if (write && (address == 3'd1) && !dlab && writedata[1] && tx_empty) thre_pend <= 1'b1; // IER THRE enable while empty
            if (thr_write) thre_pend <= 1'b0;
            if (iir_read && iir_id == 4'b0010) thre_pend <= 1'b0;
        end
    end

    //------------------------------------------------------------------
    // Register writes
    //------------------------------------------------------------------
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            ier <= 8'd0; lcr <= 8'd0; mcr <= 8'd0; scr <= 8'd0;
            dll <= 8'd0; dlm <= 8'd0; fcr_trig <= 2'd0;
        end
        else if (write) begin
            case (address)
                3'd0: if (dlab) dll <= writedata[7:0];
                3'd1: if (dlab) dlm <= writedata[7:0]; else ier <= {4'd0, writedata[3:0]};
                3'd2: fcr_trig <= writedata[7:6];
                3'd3: lcr <= writedata[7:0];
                3'd4: mcr <= {3'd0, writedata[4:0]};
                3'd7: scr <= writedata[7:0];
                default: ;
            endcase
        end
    end

    //------------------------------------------------------------------
    // Register reads (registered; side effects only on the strobe)
    //------------------------------------------------------------------
    always @(posedge clk or negedge reset_n) begin
        if (!reset_n) readdata <= 32'd0;
        else if (read) begin
            case (address)
                3'd0: readdata <= {24'd0, dlab ? dll : (rx_empty ? 8'd0 : rx_head[7:0])};
                3'd1: readdata <= {24'd0, dlab ? dlm : ier};
                3'd2: readdata <= {24'd0, 2'b11, 2'b00, iir_id};   // FIFOs enabled
                3'd3: readdata <= {24'd0, lcr};
                3'd4: readdata <= {24'd0, mcr};
                3'd5: readdata <= {24'd0, lsr};
                3'd6: readdata <= {24'd0, msr};
                default: readdata <= {24'd0, scr};
            endcase
        end
    end

endmodule
