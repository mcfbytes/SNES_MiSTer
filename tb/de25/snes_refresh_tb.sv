// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/snes_refresh.sh's bench: SNES.sv's own download, WRAM clear and reset text (extracted), one build's
// rtl/sdram.sv and the strict chip model, from power-up through a cart download and the full clear to the reset's end.
`timescale 1ps/1ps
module snes_refresh_tb;
parameter GAP   = 6;       // clk_sys from one ioctl_wr to the next
parameter WORDS = 200000;  // download length
parameter MUT   = 0;       // 1: refresh requests held off in the download (the bench must fail)
localparam T = 11640;

reg clk_mem = 0, clk_sys = 0, clk_ph = 0;
initial forever #(T/2) clk_mem = ~clk_mem;
initial begin #(T/2); forever begin clk_sys = 1; #(2*T); clk_sys = 0; #(2*T); end end
always @(clk_mem) clk_ph <= #6747 clk_mem;
reg clock_locked = 0;
initial #500000 clock_locked = 1;

reg         ioctl_download = 0, ioctl_wr = 0;
reg   [7:0] ioctl_index = 0;
reg  [24:0] ioctl_addr = 0;
reg  [15:0] ioctl_dout = 0;
reg  [63:0] status = 0;
wire        cart_download, reset;
reg         HVCNT_ATZERO = 0;
wire        SNES_SYSCLKR_CE = 0, SNES_SYSCLKF_CE = 0, SNES_REFRESH = 0;
reg         old_downloading = 0;
always @(posedge clk_sys) old_downloading <= cart_download;

wire        SDRAM_CLK, SDRAM_CKE, SDRAM_nCS, SDRAM_nWE, SDRAM_nRAS, SDRAM_nCAS, SDRAM_DQML, SDRAM_DQMH;
wire [12:0] SDRAM_A;
wire  [1:0] SDRAM_BA;
wire [15:0] SDRAM_DQ;
reg         RESET_N = 0;
`ifdef MISTER_DE25
wire[23:0] ROM_ADDR;
wire       ROM_OE_N, ROM_WE_N, ROM_WORD;
wire[15:0] ROM_D, ROM_Q;
wire[16:0] WRAM_ADDR;
wire       WRAM_CE_N, WRAM_OE_N, WRAM_WE_N;
wire [7:0] WRAM_Q, WRAM_D;
`endif
`include "rf_cdl.vh"
`include "rf_dl.vh"
`include "rf_rst.vh"
`include "rf_mem.vh"
assign reset = cart_download | clearing_ram | !clock_locked;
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
initial if (MUT) force dl_refresh = 1'b0;

reg cc = 0;
always @(SDRAM_CLK) cc <= #1000 SDRAM_CLK;
snes_sdram_model chip (.clk(cc), .a(SDRAM_A), .ba(SDRAM_BA), .ncs(SDRAM_nCS), .nras(SDRAM_nRAS),
	.ncas(SDRAM_nCAS), .nwe(SDRAM_nWE), .dqml(SDRAM_DQML), .dqmh(SDRAM_DQMH), .dq(SDRAM_DQ));

// ---- command order and refresh age: a REFRESH renews one row of all banks, an ACTIVE renews its own ----
integer phase = 0;                    // 0 power-up, 1 download, 2 clear, 3 reset after the clear
integer nref [0:3], rr = 0, seq_bad = 0, k, b;
time    maxgap [0:3], lastref = 0, t0 [0:3], renew [0:4*8192-1], age, worst [0:3];
reg     seen_mrs = 0, seen_pre = 0;
initial begin
	for (k = 0; k < 4; k = k + 1) begin nref[k] = 0; maxgap[k] = 0; t0[k] = 0; worst[k] = 0; end
	for (k = 0; k < 4*8192; k = k + 1) renew[k] = 0;
end
task touch(input integer i); begin
	age = $time - renew[i];
	if (seen_mrs && renew[i] > 0 && age > worst[phase]) worst[phase] = age;
	renew[i] = $time;
end endtask
always @(posedge cc) if (!SDRAM_nCS) case ({SDRAM_nRAS, SDRAM_nCAS, SDRAM_nWE})
	3'b010: begin seen_pre = 1; if (!SDRAM_A[10]) seq_bad = seq_bad + 1; end
	3'b000: begin
		// one mode word: CL 2, burst 1, single writes, bank 0, after PRECHARGE ALL (no REFRESH between, as on the DE10)
		if (seen_mrs || !seen_pre || SDRAM_BA != 0 || SDRAM_A != 13'h220) seq_bad = seq_bad + 1;
		seen_mrs = 1;
	end
	3'b001: begin
		nref[phase] = nref[phase] + 1;
		if (lastref > t0[phase] && $time - lastref > maxgap[phase]) maxgap[phase] = $time - lastref;
		lastref = $time;
		for (b = 0; b < 4; b = b + 1) touch(b * 8192 + rr);
		rr = (rr + 1) % 8192;
	end
	3'b011: begin
		if (!seen_mrs) seq_bad = seq_bad + 1;
		if (phase == 2 && !SDRAM_BA[1]) seq_bad = seq_bad + 1;   // the clear writes channel 1 only
		touch(SDRAM_BA * 8192 + SDRAM_A);
	end
	default: ;
endcase
task sys(input integer n); repeat (n) @(posedge clk_sys); endtask
task go(input integer p); begin phase = p; t0[p] = $time; end endtask
function [15:0] dat(input integer i); dat = i * 32'h9E37 ^ (i >> 7); endfunction

integer i, wrong = 0, wwrong = 0;
reg [23:0] ba24;
initial begin
	#500000 sys(20000);
	go(1); ioctl_index = 1; ioctl_download <= 1; sys(8);
	for (i = 0; i < WORDS; i = i + 1) begin
		ioctl_addr <= 512 + 2 * i; ioctl_dout <= dat(i); ioctl_wr <= 1; sys(1); ioctl_wr <= 0;
		sys(i % 5000 == 4999 ? 7000 : i % 97 == 0 ? 60 + i % 12 : GAP - 1);   // disk stalls and idle-refresh edges
	end
	ioctl_download <= 0;
	wait (clearing_ram); go(2);
	wait (!clearing_ram); go(3);
	sys(60000); HVCNT_ATZERO <= 1; sys(1); HVCNT_ATZERO <= 0; sys(4);
	for (i = 0; i < WORDS; i = i + 1) begin
		ba24 = 2 * i;
		if (chip.peek({1'b0, ba24[23]}, ba24[13:1], ba24[22:14]) !== dat(i)) wrong = wrong + 1;
	end
	for (i = 0; i < 131072; i = i + 2) begin
		ba24 = i;
		if (chip.peek({1'b1, 1'b0}, ba24[13:1], ba24[22:14]) !== {(i[8]^i[2]) ? 8'h66 : 8'h99, (i[8]^i[2]) ? 8'h66 : 8'h99})
			wwrong = wwrong + 1;
	end
	for (k = 0; k < 4; k = k + 1)
		$display("%0s: %0d REFRESH in %0d us, longest gap %0d ns, oldest row when renewed %0d us", k == 0 ? "power-up" :
			k == 1 ? "download" : k == 2 ? "clear" : "reset", nref[k], ((k == 3 ? $time : t0[k+1]) - t0[k]) / 1000000,
			maxgap[k] / 1000, worst[k] / 1000000);
	$display("download words %0d wrong %0d; WRAM words wrong %0d; command order faults %0d; RESET_N %b", WORDS, wrong, wwrong, seq_bad, RESET_N);
	chip.report("chip");
	if (wrong + wwrong + seq_bad + chip.v_trcd + chip.v_trp + chip.v_trp_ref + chip.v_trc + chip.v_trfc + chip.v_trrd +
	    chip.v_noact + chip.v_actopen + chip.v_refopen + chip.v_dqclash + chip.v_setup + chip.v_hold == 0
	    && maxgap[1] < 7800000 && worst[1] < 64000000000 && worst[2] < 64000000000 && worst[3] < 64000000000
	    && nref[1] > 0 && RESET_N) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule
`ifndef MISTER_DE25
module altddio_out #(parameter extend_oe_disable = "OFF", intended_device_family = "Cyclone V", invert_output = "OFF",
	lpm_hint = "UNUSED", lpm_type = "altddio_out", oe_reg = "UNREGISTERED", power_up_high = "OFF", width = 1)
	(input [width-1:0] datain_h, datain_l, input outclock, output [width-1:0] dataout, input aclr, aset, oe, outclocken,
	 sclr, sset);
	reg [width-1:0] h = 0, l = 0;
	always @(posedge outclock) h <= datain_h;
	always @(negedge outclock) l <= datain_l;
	assign dataout = outclock ? h : l;
endmodule
`endif
