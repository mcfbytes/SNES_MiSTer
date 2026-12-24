// SPDX-License-Identifier: GPL-3.0-or-later
//============================================================================
//  ddram_a5.sv -- the SNES core's DDRAM port on the DE25-Nano, for rtl/ddram.sv (de25/ROUTEA-NOTES.md, "Savestates and
//  MSU-1 data"); the Super Game Boy port's file, less its region switch
//  Copyright (c) 2017,2019 Sorgelig (the interface and its use)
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

// One read stream, 32 words of read-ahead in bursts of 8. A request for the next word pops it; any other address, or
// the same one again, starts a new stream. PRIME: a new stream answers only once 24 words are here.
module ddram_a5_stream #(
	parameter [0:0] PRIME = 1'b0
) (
	input  wire        clk,
	input  wire        rst,       // forget what was read ahead; a request is still answered
	input  wire        inval,     // the same, after a write
	input  wire        req,       // toggles; addr holds until ack equals it
	input  wire [28:0] addr,
	output reg         ack,
	output reg  [63:0] dout,
	output wire        need,      // room for a burst at fa
	output reg  [28:0] fa,
	output reg   [5:0] cnt,       // words here
	input  wire        issue,     // the burst at fa goes out in this cycle
	input  wire        dv,
	input  wire [63:0] din
);

reg        pend = 1'b0, g = 1'b0, act = 1'b0, prim = 1'b0, drop = 1'b0;
reg [28:0] pa = 29'd0, nxt = 29'd0;
reg  [4:0] wp = 5'd0, rp = 5'd0;
reg [63:0] q = 64'd0;
initial begin ack = 1'b0; dout = 64'd0; fa = 29'd0; cnt = 6'd0; end

wire flush = pend & ~g & ~(act & (pa == nxt));
wire kill  = flush | inval | (rst & act & ~pend & ~g);
wire take  = dv & ~drop & ~kill;
assign need  = act & (cnt <= 6'd24) & ~kill;

wire [63:0] mq;
snes_a5_mlab #(.AW(5), .DW(64)) mem(.clk(clk), .we(take), .d(din), .wa(wp), .ra(rp), .q(mq));

always @(posedge clk) begin
	pend <= (req != ack) & ~g;
	pa   <= addr;
	q    <= mq;
	g    <= pend & ~g & ~kill & (prim ? cnt >= 6'd24 : cnt != 6'd0);
	cnt  <= cnt + {5'd0, take} - {5'd0, g};
	if (take) wp <= wp + 5'd1;
	if (g) begin
		dout <= q;
		ack  <= req;
		rp   <= rp + 5'd1;
		nxt  <= nxt + 29'd1;
		prim <= 1'b0;
	end
	if (issue) begin
		fa   <= fa + 29'd8;
		drop <= 1'b0;
	end
	if (kill) begin
		act  <= flush;
		drop <= 1'b1;             // the words of a burst still under way
		cnt  <= 6'd0;
		wp   <= 5'd0;
		rp   <= 5'd0;
		nxt  <= pa;
		fa   <= pa;
		prim <= PRIME;
	end
end

endmodule


module ddram
(
	input  wire        DDRAM_CLK,

	input  wire        DDRAM_BUSY,
	output wire  [7:0] DDRAM_BURSTCNT,
	output wire [28:0] DDRAM_ADDR,
	input  wire [63:0] DDRAM_DOUT,
	input  wire        DDRAM_DOUT_READY,
	output wire        DDRAM_RD,
	output wire [63:0] DDRAM_DIN,
	output wire  [7:0] DDRAM_BE,
	output wire        DDRAM_WE,

	input  wire        cache_rst,

	// savestates; rom_we, rom_be and rom_din are taken at the first edge after rom_req moves
	input  wire [31:3] rdaddr,
	output wire [63:0] dout,
	input  wire [63:0] rom_din,
	input  wire  [7:0] rom_be,
	input  wire        rom_we,
	input  wire        rom_req,
	output wire        rom_ack,

	// MSU-1 data, read only
	input  wire [31:3] rdaddr2,
	output wire [63:0] dout2,
	input  wire        rd_req2,
	output wire        rd_ack2
);

// the savestate port's requests, sorted into reads (r_req) and writes: rom_ack is the parity of both answers
reg         seen = 1'b0, r_req = 1'b0, w_pend = 1'b0, w_ack = 1'b0;
reg  [28:0] r_a = 29'd0;
reg [100:0] w_d = 101'd0;
wire        r_ack;
assign rom_ack = w_ack ^ r_ack;

// 16 writes wait here, so a save never waits for the port: its handler has no wait either
reg   [3:0] qw = 4'd0, qr = 4'd0;
reg   [4:0] qn = 5'd0;
wire        q_push = w_pend & ~qn[4];
wire        q_pop;
wire [100:0] qo;
snes_a5_mlab #(.AW(4), .DW(101)) wq(.clk(DDRAM_CLK), .we(q_push), .d(w_d), .wa(qw), .ra(qr), .q(qo));

always @(posedge DDRAM_CLK) begin
	seen <= rom_req;
	if (seen != rom_req) begin
		if (rom_we) begin
			w_pend <= 1'b1;
			w_d    <= {rom_be, rdaddr, rom_din};
		end
		else begin
			r_req <= ~r_req;
			r_a   <= rdaddr;
		end
	end
	if (q_push) begin
		w_pend <= 1'b0;
		w_ack  <= ~w_ack;
		qw     <= qw + 4'd1;
	end
	if (q_pop) qr <= qr + 4'd1;
	qn <= qn + {4'd0, q_push} - {4'd0, q_pop};
end

// one read burst at a time; writes go first and need not wait for it (they drop the savestate stream)
reg         o_rd = 1'b0, o_wr = 1'b0, infl = 1'b0, ic = 1'b0;
reg   [2:0] left = 3'd0;
reg  [28:0] o_a = 29'd0;
reg  [63:0] o_d = 64'd0;
reg   [7:0] o_be = 8'd0;
wire        need0, need1;
wire [28:0] fa0, fa1;
wire  [5:0] cnt0, cnt1;
wire        slot = ~DDRAM_BUSY | ~(o_rd | o_wr);
wire        go   = slot & ~infl & (qn == 5'd0) & (need0 | need1);
wire        pick = need1 & (~need0 | (cnt1 < cnt0));   // the emptier stream first
assign      q_pop = slot & (qn != 5'd0);

always @(posedge DDRAM_CLK) begin
	if (slot) begin
		o_rd <= go;
		o_wr <= q_pop;
	end
	if (q_pop) {o_be, o_a, o_d} <= qo;
	if (go) begin
		o_be <= 8'hFF;
		o_a  <= pick ? fa1 : fa0;
		ic   <= pick;
		infl <= 1'b1;
		left <= 3'd7;
	end
	else if (infl & DDRAM_DOUT_READY) begin
		left <= left - 3'd1;
		if (left == 3'd0) infl <= 1'b0;
	end
end

ddram_a5_stream #(.PRIME(1'b1)) ss(.clk(DDRAM_CLK), .rst(cache_rst), .inval(q_push), .req(r_req), .addr(r_a), .ack(r_ack),
	.dout(dout), .need(need0), .fa(fa0), .cnt(cnt0), .issue(go & ~pick), .dv(infl & DDRAM_DOUT_READY & ~ic),
	.din(DDRAM_DOUT));
ddram_a5_stream #(.PRIME(1'b0)) msu(.clk(DDRAM_CLK), .rst(cache_rst), .inval(1'b0), .req(rd_req2), .addr(rdaddr2), .ack(rd_ack2),
	.dout(dout2), .need(need1), .fa(fa1), .cnt(cnt1), .issue(go & pick), .dv(infl & DDRAM_DOUT_READY & ic),
	.din(DDRAM_DOUT));

assign DDRAM_BURSTCNT = o_wr ? 8'd1 : 8'd8;
assign DDRAM_ADDR     = o_a;
assign DDRAM_RD       = o_rd;
assign DDRAM_WE       = o_wr;
assign DDRAM_DIN      = o_d;
assign DDRAM_BE       = o_be;

endmodule

`default_nettype wire
