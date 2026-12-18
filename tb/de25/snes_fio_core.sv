// SPDX-License-Identifier: GPL-3.0-or-later
// tb/fio_tb.sv's core under FIO_TB_SNES (tb/de25/snes_fio.sh): SNES.sv's download path, as the DE25 build reads it,
// with rtl/sdram.sv's DE25 form and T04's chip model. The SNES.sv text comes from snes_fio.sh's extracts:
// snes_fio_cdl.vh and snes_fio_dl.vh (the download decode), snes_fio_rst.vh (RESET_N, RESET_REFRESH) and
// snes_fio_mem.vh (from mem_fill_addr to the sdram instance). The core is held in reset and never reads ROM or WRAM;
// it has no ioctl_wait.
`timescale 1ns/1ps
`default_nettype none

module snes_fio_core
#(
	parameter real SYS_HP = 23.280, // clk_sys half period, ns (fio_tb's)
	parameter real PH     = 6.747,  // SDRAM_CLK phase, ns (de25/core_mhz)
	parameter integer SEED = 1
)
(
	input  wire        p_clk,
	input  wire        p_dl,
	input  wire [15:0] p_idx,
	input  wire        p_wr,
	input  wire [26:0] p_addr,
	input  wire [15:0] p_dout,
	output wire        wait_o,
	output wire        busy
);

assign wait_o = 1'b0;
assign busy   = 1'b0;

// fio_tb's log of the writes the core sees (its play_window checks read n, lg_a, lg_d, overruns)
localparam integer LOGN = 65536;
integer n = 0, overruns = 0;
reg [26:0] lg_a [0:LOGN-1];
reg [15:0] lg_d [0:LOGN-1];
always @(posedge p_clk) if (p_wr) begin
	if (n < LOGN) begin lg_a[n] = p_addr; lg_d[n] = p_dout; end
	n = n + 1;
end

// SNES.sv's names
wire        clk_sys = p_clk;
reg         clk_mem = 1'b0, clk_ph = 1'b0;
initial begin #2.1; forever #(SYS_HP / 4.0) clk_mem = ~clk_mem; end   // fio_tb's clk_sys starts at 2.1 ns
always @(clk_mem) clk_ph <= #(PH) clk_mem;
reg         clock_locked = 1'b0;
initial #500 clock_locked = 1'b1;

wire        ioctl_download = p_dl;
wire  [7:0] ioctl_index = p_idx[7:0];
wire        ioctl_wr = p_wr;
wire [24:0] ioctl_addr = p_addr[24:0];
wire [15:0] ioctl_dout = p_dout;
reg  [63:0] status = 64'd0;
wire        reset = 1'b1;
wire        HVCNT_ATZERO = 1'b0;
wire        SNES_SYSCLKR_CE = 1'b0, SNES_SYSCLKF_CE = 1'b0, SNES_REFRESH = 1'b0;
reg         old_downloading = 1'b0;
always @(posedge clk_sys) old_downloading <= cart_download;   // SNES.sv, STATE SAVE/LOAD

wire        SDRAM_CLK, SDRAM_CKE, SDRAM_nCS, SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_DQML, SDRAM_DQMH;
wire [12:0] SDRAM_A;
wire  [1:0] SDRAM_BA;
wire [15:0] SDRAM_DQ;

// SNES.sv declares these above its port lists under MISTER_DE25, outside the extracts
reg        RESET_N = 0;
wire[23:0] ROM_ADDR;
wire       ROM_OE_N, ROM_WE_N, ROM_WORD;
wire[15:0] ROM_D, ROM_Q;
wire[16:0] WRAM_ADDR;
wire       WRAM_CE_N, WRAM_OE_N, WRAM_WE_N;
wire [7:0] WRAM_Q, WRAM_D;

`include "snes_fio_cdl.vh"
`include "snes_fio_dl.vh"
`include "snes_fio_rst.vh"
`include "snes_fio_mem.vh"

assign ROM_ADDR = 24'd0;
assign ROM_OE_N = 1'b1;
assign ROM_WE_N = 1'b1;
assign ROM_WORD = 1'b0;
assign ROM_D = 16'd0;
assign WRAM_ADDR = 17'd0;
assign WRAM_CE_N = 1'b1;
assign WRAM_OE_N = 1'b1;
assign WRAM_WE_N = 1'b1;
assign WRAM_D = 8'd0;
assign SDRAM_SNI_ADDR = 25'd0;
assign SDRAM_SNI_DATA = 8'd0;
assign SDRAM_SNI_RD = 1'b0;
assign SDRAM_SNI_WR = 1'b0;

snes_sdram_model #(.SEED(SEED)) chip
(
	.clk(SDRAM_CLK), .a(SDRAM_A), .ba(SDRAM_BA), .ncs(SDRAM_nCS), .nras(SDRAM_nRAS), .ncas(SDRAM_nCAS),
	.nwe(SDRAM_nWE), .dqml(SDRAM_DQML), .dqmh(SDRAM_DQMH), .dq(SDRAM_DQ)
);

// the word the controller stores for a download write at core byte address a (sdram.sv: bank {0, a[23]}, row
// a[13:1], column a[22:14])
function [15:0] word_at(input [23:0] a);
	word_at = chip.peek({1'b0, a[23]}, a[13:1], {1'b0, a[22:14]});
endfunction

// REFRESH to the next command, at the chip's clock: the shortest REFRESH -> ACTIVE and REFRESH -> REFRESH (ns)
realtime t_ref = -1.0, min_ra = 1.0e9, min_rr = 1.0e9;
integer  n_ref = 0, n_ref_dl = 0, n_idle_rfs = 0, n_pend = 0, n_dlwr = 0;
always @(posedge SDRAM_CLK) if (!SDRAM_nCS) case ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE})
	3'b001: begin
		if (t_ref >= 0 && $realtime - t_ref < min_rr) min_rr = $realtime - t_ref;
		t_ref = $realtime; n_ref = n_ref + 1;
		if (sdram_download_en) n_ref_dl = n_ref_dl + 1;
	end
	3'b011: if (t_ref >= 0 && $realtime - t_ref < min_ra) min_ra = $realtime - t_ref;
	default: ;
endcase
// coverage of 3ac236a's paths: idle refreshes, writes held over one, download writes issued
always @(posedge clk_sys) begin
	if (dl_idle_rfs) n_idle_rfs = n_idle_rfs + 1;
	if (ioctl_wr & |dl_hold) n_pend = n_pend + 1;
	if (dl_wr) n_dlwr = n_dlwr + 1;
end

endmodule

`default_nettype wire
