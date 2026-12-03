//============================================================================
//  emu_ports.vh -- the port list of a MiSTer core's `emu` module on the DE25-Nano, included by the core's emu source
//  inside its module header. The ports are MiSTer's emu interface (Template_MiSTer sys/ conventions); this file only
//  lists them so every DE25 top and core shares one copy.
//  Based on MiSTer's Template_MiSTer sys/emu_ports.vh: its ports, groups and order, with the optional groups below added.
//
//  Copyright (C) 2026 Ruben Aparicio (@raparici). GPL-2.0-or-later, as MiSTer's framework.
//
//  Optional groups: MISTER_FB (framebuffer in DDR), MISTER_FB_PALETTE (its 8-bit palette), MISTER_DUAL_SDRAM (a
//  second SDRAM board), BIGMIG_CORE (BigMig's framebuffer byte swap and RTG pointer sprite), HYBRID_EMU (BigMig's chip
//  seam on the HPS h2f bridge). Without any of them the list is the stock one and ends at OSD_STATUS.
//============================================================================

// clocks, reset, the HPS bus to hps_io
input         CLK_50M,
input         RESET,             // asynchronous, from the top; usable as the power-on reset
inout  [45:0] HPS_BUS,

// video
output        CLK_VIDEO,         // video clock (often CLK_SYS)
output        CE_PIXEL,          // pixel enable on CLK_VIDEO
output [12:0] VIDEO_ARX,         // aspect ratio X; [12] = 1: [11:0] is a scaled size
output [12:0] VIDEO_ARY,         // aspect ratio Y; same encoding
output  [7:0] VGA_R,
output  [7:0] VGA_G,
output  [7:0] VGA_B,
output        VGA_HS,
output        VGA_VS,
output        VGA_DE,            // not (HBlank or VBlank)
output        VGA_F1,            // interlace field
output [1:0]  VGA_SL,            // scanline level
output        VGA_SCALER,        // route the analog output through the scaler
output        VGA_DISABLE,       // analog output off
input  [11:0] HDMI_WIDTH,
input  [11:0] HDMI_HEIGHT,
output        HDMI_FREEZE,
output        HDMI_BLACKOUT,
output        HDMI_BOB_DEINT,

`ifdef MISTER_FB
// framebuffer in DDR, read by the scaler
//   FB_FORMAT [2:0]: 3 = 8 bpp palette, 4 = 16 bpp, 5 = 24 bpp, 6 = 32 bpp; [3]: 16 bpp as 1555 (else 565);
//   [4]: BGR order (16/24/32 bpp). FB_STRIDE: bytes per line, 0 = rounded up to 256.
output        FB_EN,
`ifdef BIGMIG_CORE
output  [5:0] FB_FORMAT,         // [5]: byte-swap the read (BigMig RTG "Swap Bytes")
`else
output  [4:0] FB_FORMAT,
`endif
output [11:0] FB_WIDTH,
output [11:0] FB_HEIGHT,
output [31:0] FB_BASE,
output [13:0] FB_STRIDE,
input         FB_VBL,
input         FB_LL,
output        FB_FORCE_BLANK,
`ifdef MISTER_FB_PALETTE
// palette of the 8 bpp mode
output        FB_PAL_CLK,
output  [7:0] FB_PAL_ADDR,
output [23:0] FB_PAL_DOUT,
input  [23:0] FB_PAL_DIN,
output        FB_PAL_WR,
`ifdef BIGMIG_CORE
// BigMig: the RTG mouse pointer, written into the scan-out overlay (FB_PAL_CLK domain)
output        FB_SPRITE_WR,
output  [8:0] FB_SPRITE_ADDR,
output [15:0] FB_SPRITE_DOUT,
`endif
`endif
`endif

// LEDs and buttons
output        LED_USER,          // 1 = on
output  [1:0] LED_POWER,         // [1]: the core alone drives it with [0]; 2'b00 leaves it to the system
output  [1:0] LED_DISK,          // as LED_POWER
output  [1:0] BUTTONS,           // pressed, active high: [1] user, [0] OSD

// audio
input         CLK_AUDIO,
output [15:0] AUDIO_L,
output [15:0] AUDIO_R,
output        AUDIO_S,           // 1 = signed samples
output  [1:0] AUDIO_MIX,         // stereo mix: 0 none, 1 25 %, 2 50 %, 3 mono

// ADC
inout   [3:0] ADC_BUS,

// SD card over SPI
output        SD_SCK,
output        SD_MOSI,
input         SD_MISO,
output        SD_CS,
input         SD_CD,

// DDR (HPS memory): high latency, wide
output        DDRAM_CLK,
input         DDRAM_BUSY,
output  [7:0] DDRAM_BURSTCNT,
output [28:0] DDRAM_ADDR,
input  [63:0] DDRAM_DOUT,
input         DDRAM_DOUT_READY,
output        DDRAM_RD,
output [63:0] DDRAM_DIN,
output  [7:0] DDRAM_BE,
output        DDRAM_WE,

// SDRAM board: low latency
output        SDRAM_CLK,
output        SDRAM_CKE,
output [12:0] SDRAM_A,
output  [1:0] SDRAM_BA,
inout  [15:0] SDRAM_DQ,
output        SDRAM_DQML,
output        SDRAM_DQMH,
output        SDRAM_nCS,
output        SDRAM_nCAS,
output        SDRAM_nRAS,
output        SDRAM_nWE,

`ifdef MISTER_DUAL_SDRAM
// second SDRAM board; with SDRAM2_EN low every SDRAM2 output must go to Z
input         SDRAM2_EN,
output        SDRAM2_CLK,
output [12:0] SDRAM2_A,
output  [1:0] SDRAM2_BA,
inout  [15:0] SDRAM2_DQ,
output        SDRAM2_nCS,
output        SDRAM2_nCAS,
output        SDRAM2_nRAS,
output        SDRAM2_nWE,
`endif

// UART
input         UART_CTS,
output        UART_RTS,
input         UART_RXD,
output        UART_TXD,
output        UART_DTR,
input         UART_DSR,

// user port, open drain: [0] D+/RX, [1] D-/TX, [6:2] USR2..USR6; drive 1 to read USER_IN
input   [6:0] USER_IN,
output  [6:0] USER_OUT,

input         OSD_STATUS

`ifdef HYBRID_EMU
// BigMig: the Emu68 chip seam, an AXI4-Lite slave reached from the HPS h2f bridge through the top's AXI4-to-Lite
// adapter, on the bridge clock (100 MHz). The comma after OSD_STATUS lives here, so the stock list is unchanged.
,
input         h2f_aclk,
input         h2f_arstn,
input  [24:0] h2f_awaddr,
input   [2:0] h2f_awprot,
input         h2f_awvalid,
output        h2f_awready,
input  [31:0] h2f_wdata,
input   [3:0] h2f_wstrb,
input         h2f_wvalid,
output        h2f_wready,
output  [1:0] h2f_bresp,
output        h2f_bvalid,
input         h2f_bready,
input  [24:0] h2f_araddr,
input   [2:0] h2f_arsize,        // access size of a chip-RAM read
input   [2:0] h2f_arprot,
input         h2f_arvalid,
output        h2f_arready,
output [31:0] h2f_rdata,
output  [1:0] h2f_rresp,
output        h2f_rvalid,
input         h2f_rready,
output        h2f_ipl_irq        // the seam's interrupt level, to the HPS (f2h_irq1_in[0])
`endif
