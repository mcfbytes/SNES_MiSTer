// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  snes_ram_a5.sv -- the SNES core's RAM cores on the DE25-Nano (Agilex 5)
//
//  This program is free software; you can redistribute it and/or modify it
//  under the terms of the GNU General Public License as published by the Free
//  Software Foundation; either version 3 of the License, or (at your option)
//  any later version.
//
//  This program is distributed in the hope that it will be useful, but WITHOUT
//  ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
//  FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
//  more details.
//
//  You should have received a copy of the GNU General Public License along
//  with this program.  If not, see <https://www.gnu.org/licenses/>.
//============================================================================

`default_nettype none

// tb/de25/snes_ram.sh defines SNES_A5_RDW_X: an array read of the word written in that clock then reads X.
`ifdef SNES_A5_RDW_X
`define A5_RAW(hit, w, v) ((hit) ? {w{1'bx}} : (v))
`else
`define A5_RAW(hit, w, v) (v)
`endif

// The inferred cores behind de25/rtl/snes_ram_a5.vhd, forms F1-F8 of de25/SPEC.md 5.3 (notes: de25/WAVE1-NOTES.md).
// Every array is no_rw_check: the DE10's read-during-write answers are built in logic around it.

// F1: one port, read data one clock after the address, a write reads its own new data.
module snes_a5_sp #(
	parameter AW = 8,
	parameter DW = 8,
	parameter NW = 2**AW
) (
	input  wire          clk,
	input  wire [AW-1:0] addr,
	input  wire [DW-1:0] d,
	input  wire          we,
	output wire [DW-1:0] q
);

(* ramstyle = "no_rw_check" *) reg [DW-1:0] mem [0:NW-1];
reg [DW-1:0] q_raw = 0, d_q = 0;
reg          new_q = 0;
integer i;

initial for (i = 0; i < NW; i = i + 1) mem[i] = 0;

always @(posedge clk) begin
	if (we) mem[addr] <= d;
	q_raw <= `A5_RAW(we, DW, mem[addr]);
	new_q <= we;
	d_q   <= d;
end

assign q = new_q ? d_q : q_raw;

endmodule


// F2: two ports of one width on one clock, both reading and writing; each port reads its own new data. The other
// port's write in that clock: OLD=0 reads the M20K's answer (DONT_CARE, the DE10's setting), OLD=1 the old word.
module snes_a5_tdp #(
	parameter AW  = 8,
	parameter DW  = 8,
	parameter OLD = 0
) (
	input  wire          clk,
	input  wire [AW-1:0] addr_a,
	input  wire [DW-1:0] d_a,
	input  wire          we_a,
	output wire [DW-1:0] q_a,
	input  wire [AW-1:0] addr_b,
	input  wire [DW-1:0] d_b,
	input  wire          we_b,
	output wire [DW-1:0] q_b
);

(* ramstyle = "no_rw_check" *) reg [DW-1:0] mem [0:2**AW-1];
reg [DW-1:0] qa_raw = 0, qb_raw = 0, fa = 0, fb = 0;
reg          sa = 0, sb = 0;
integer i;

initial for (i = 0; i < 2**AW; i = i + 1) mem[i] = 0;

assign q_a = sa ? fa : qa_raw;
assign q_b = sb ? fb : qb_raw;

generate
if (OLD == 0) begin : g_dc
	always @(posedge clk) begin
		if (we_a) mem[addr_a] <= d_a;
		qa_raw <= `A5_RAW(we_a || (we_b && addr_b == addr_a), DW, mem[addr_a]);
		sa <= we_a;
		fa <= d_a;
	end

	always @(posedge clk) begin
		if (we_b) mem[addr_b] <= d_b;
		qb_raw <= `A5_RAW(we_b || (we_a && addr_a == addr_b), DW, mem[addr_b]);
		sb <= we_b;
		fb <= d_b;
	end
end else begin : g_old
	reg [AW-1:0] pa_addr = 0, pb_addr = 0;
	reg [DW-1:0] pa_d = 0, pb_d = 0;
	reg          pa_we = 0, pb_we = 0;
	// writes land a clock late and are forwarded meanwhile; of two to one word, B's lands (undefined on the DE10)
	wire         pa_lands = pa_we && !(pb_we && pb_addr == pa_addr);

	always @(posedge clk) begin
		pa_we <= we_a; pa_addr <= addr_a; pa_d <= d_a;
		pb_we <= we_b; pb_addr <= addr_b; pb_d <= d_b;
	end

	always @(posedge clk) begin
		if (pa_lands) mem[pa_addr] <= pa_d;
		qa_raw <= `A5_RAW((pa_lands && pa_addr == addr_a) || (pb_we && pb_addr == addr_a), DW, mem[addr_a]);
		sa <= 1'b1;
		if (we_a)                                fa <= d_a;
		else if (pb_we && pb_addr == addr_a)     fa <= pb_d;
		else if (pa_we && pa_addr == addr_a)     fa <= pa_d;
		else                                     sa <= 1'b0;
	end

	always @(posedge clk) begin
		if (pb_we) mem[pb_addr] <= pb_d;
		qb_raw <= `A5_RAW((pa_lands && pa_addr == addr_b) || (pb_we && pb_addr == addr_b), DW, mem[addr_b]);
		sb <= 1'b1;
		if (we_b)                                fb <= d_b;
		else if (pb_we && pb_addr == addr_b)     fb <= pb_d;
		else if (pa_we && pa_addr == addr_b)     fb <= pa_d;
		else                                     sb <= 1'b0;
	end
end
endgenerate

endmodule


// F3/F4: a narrow port A and a wide port B on one clock as WDW/NDW lanes of F2; lane 0 is the wide word's low bits.
// Narrow address n is wide word n / R, lane n mod R; A's read goes through a lane select taken with its address.
module snes_a5_lanes #(
	parameter NAW = 9,
	parameter NDW = 8,
	parameter WAW = 8,
	parameter WDW = 16,
	parameter OLD = 0
) (
	input  wire           clk,
	input  wire [NAW-1:0] addr_a,
	input  wire [NDW-1:0] d_a,
	input  wire           we_a,
	output wire [NDW-1:0] q_a,
	input  wire [WAW-1:0] addr_b,
	input  wire [WDW-1:0] d_b,
	input  wire           we_b,
	output wire [WDW-1:0] q_b
);

localparam R  = WDW / NDW;
localparam LB = NAW - WAW;

wire [LB-1:0]  lane = addr_a[LB-1:0];
reg  [LB-1:0]  lane_q = 0;
wire [WDW-1:0] qa_lanes;

always @(posedge clk) lane_q <= lane;

genvar k;
generate
for (k = 0; k < R; k = k + 1) begin : g_lane
	snes_a5_tdp #(.AW(WAW), .DW(NDW), .OLD(OLD)) ram (
		.clk(clk),
		.addr_a(addr_a[NAW-1:LB]), .d_a(d_a), .we_a(we_a && lane == k), .q_a(qa_lanes[k*NDW +: NDW]),
		.addr_b(addr_b), .d_b(d_b[k*NDW +: NDW]), .we_b(we_b), .q_b(q_b[k*NDW +: NDW])
	);
end
endgenerate

assign q_a = qa_lanes[lane_q*NDW +: NDW];

endmodule


// F8: write on the clock (address, data and enable registered), read asynchronous from rdaddress, in MLAB.
module snes_a5_mlab #(
	parameter AW = 5,
	parameter DW = 8
) (
	input  wire          clk,
	input  wire          we,
	input  wire [DW-1:0] d,
	input  wire [AW-1:0] wa,
	input  wire [AW-1:0] ra,
	output wire [DW-1:0] q
);

(* ramstyle = "MLAB, no_rw_check" *) reg [DW-1:0] mem [0:2**AW-1];
integer i;

initial for (i = 0; i < 2**AW; i = i + 1) mem[i] = 0;

always @(posedge clk) if (we) mem[wa] <= d;

assign q = mem[ra];

endmodule


// F6: dpram_difclk with port A reading only, on clk_a, and port B reading and writing on clk_b (GSU CACHE).
// Copy A is written by B on clk_b and read on clk_a; copy B is an F1 on clk_b.
module snes_a5_rd2 #(
	parameter AW = 9,
	parameter DW = 8
) (
	input  wire          clk_a,
	input  wire [AW-1:0] addr_a,
	output reg  [DW-1:0] q_a,
	input  wire          clk_b,
	input  wire [AW-1:0] addr_b,
	input  wire [DW-1:0] d_b,
	input  wire          we_b,
	output wire [DW-1:0] q_b
);

(* ramstyle = "no_rw_check" *) reg [DW-1:0] mem_r [0:2**AW-1];
integer i;

initial begin
	for (i = 0; i < 2**AW; i = i + 1) mem_r[i] = 0;
	q_a = 0;
end

always @(posedge clk_b) if (we_b) mem_r[addr_b] <= d_b;
always @(posedge clk_a) q_a <= mem_r[addr_a];

snes_a5_sp #(.AW(AW), .DW(DW)) copy_b (.clk(clk_b), .addr(addr_b), .d(d_b), .we(we_b), .q(q_b));

endmodule


// F7: dpram_difclk with both ports reading and writing, port A on the falling and port B on the rising edge of clk,
// on clk2x (edges on both of clk's). Each copy takes every write and reads at its own port's edge only.
module snes_a5_x2 #(
	parameter AW = 12,
	parameter DW = 8
) (
	input  wire          clk,
	input  wire          clk2x,
	input  wire [AW-1:0] addr_a,
	input  wire [DW-1:0] d_a,
	input  wire          we_a,
	output wire [DW-1:0] q_a,
	input  wire [AW-1:0] addr_b,
	input  wire [DW-1:0] d_b,
	input  wire          we_b,
	output wire [DW-1:0] q_b
);

(* ramstyle = "no_rw_check" *) reg [DW-1:0] mem_a [0:2**AW-1];
(* ramstyle = "no_rw_check" *) reg [DW-1:0] mem_b [0:2**AW-1];
reg [DW-1:0] qa_raw = 0, qb_raw = 0, fa = 0, fb = 0;
reg          sa = 0, sb = 0;
integer i;

initial for (i = 0; i < 2**AW; i = i + 1) begin mem_a[i] = 0; mem_b[i] = 0; end

// t toggles on clk; a clk2x edge that sees t still equal to its last sample is one of clk's rising edges.
reg t = 0, s = 0;
always @(posedge clk) t <= ~t;
always @(posedge clk2x) s <= t;
wire rise = (t == s);

wire          wen = rise ? we_b : we_a;
wire [AW-1:0] wad = rise ? addr_b : addr_a;
wire [DW-1:0] wd  = rise ? d_b : d_a;

always @(posedge clk2x) begin
	if (wen) mem_a[wad] <= wd;
	if (!rise) qa_raw <= `A5_RAW(wen && wad == addr_a, DW, mem_a[addr_a]);
end

always @(posedge clk2x) begin
	if (wen) mem_b[wad] <= wd;
	if (rise) qb_raw <= `A5_RAW(wen && wad == addr_b, DW, mem_b[addr_b]);
end

always @(posedge clk2x) begin
	if (!rise) begin sa <= we_a; fa <= d_a; end
	if (rise)  begin sb <= we_b; fb <= d_b; end
end

assign q_a = sa ? fa : qa_raw;
assign q_b = sb ? fb : qb_raw;

endmodule

`undef A5_RAW
`default_nettype wire
