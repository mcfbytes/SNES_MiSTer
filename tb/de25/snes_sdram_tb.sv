// SPDX-License-Identifier: GPL-3.0-or-later
// tb/de25/snes_sdram.sh's bench: rtl/sdram.sv as the DE10 reads it (A) and a DE25 build (B), each on its own chip
// model, on one stimulus shaped as SNES.sv drives the controller (de25/SPEC.md, T04).
`timescale 1ps/1ps
module snes_sdram_tb;
parameter N      = 1000000; // requests (edges of rd0, wr0, rd1, wr1, sni_rd_req, sni_wr_req)
parameter MODE   = 0;       // 0: every pin and output equal at both clk_mem edges; 1: dout0/dout1 at clk_sys edges
                            // (arms); 2: init from all-X registers, B alone (A for contrast)
parameter PH     = 5820;    // B's SDRAM_CLK phase, ps (A's is clk inverted, 5820)
parameter SB     = 0;       // 1: one clk_mem register on B's strobes (S-B)
parameter LATE   = 0;       // 1: B delays a late ch1 read's dout1 to M10 (not compared at the M10 clk_sys edge)
parameter SA2    = 0;       // 1: assert dout0's sources hold in the clk_mem before each clk_sys rising edge
parameter SEED   = 1;
parameter STRICT = 1;       // 1: stop at the first difference
parameter NOLOCK = 0;       // the models' NO_TRAS_LOCKOUT
parameter TRACE  = 0;       // 1: print each stimulus segment's start
localparam T = 11640;

reg clk = 0, clk_sys = 0, clk_ph = 0;
initial forever #(T/2) clk = ~clk;
initial begin #(T/2); forever begin clk_sys = 1; #(2*T); clk_sys = 0; #(2*T); end end
always @(clk) clk_ph <= #PH clk;
integer cyc = 0;            // clk_mem edges; phase 0 = a clk_sys rising edge
always @(posedge clk) cyc <= cyc + 1;
wire [1:0] phs = cyc[1:0];

reg [31:0] seed = SEED;
function [31:0] rnd(input integer dummy); begin seed = seed * 32'd1664525 + 32'd1013904223; rnd = seed ^ (seed >> 16); end endfunction

// ---- what SNES.sv feeds the controller (lines 721-803 after 3ac236a), built from CPU-side strobes ----
reg init = 0;
reg [23:0] c_addr0 = 0; reg [15:0] c_din0 = 0; reg c_rd0 = 0, c_wr0 = 0, c_word0 = 0;
reg [23:0] c_addr1 = 0; reg [7:0] c_din1 = 0; reg c_rd1 = 0, c_wr1 = 0, c_rfs1 = 0;
reg [24:0] sni_addr = 0; reg [15:0] sni_din = 0; reg sni_rd_req = 0, sni_wr_req = 0, sni_word = 0;
reg cart_download = 0, ioctl_wr = 0; reg [24:0] ioctl_addr = 0; reg [15:0] ioctl_dout = 0;
reg clearing_ram = 0; reg [9:0] mem_fill_addr = 0; reg mem_fill_wait = 0;

reg [23:0] sdram_download_addr = 0; reg [15:0] sdram_download_data = 0; reg sdram_download_wr = 0, sdram_download_en = 0;
reg [1:0] dl_rfs = 0; reg [5:0] dl_idle = 0; reg dl_idle_rfs = 0; reg [1:0] dl_hold = 0; reg dl_wr_pend = 0;
wire dl_wr = (ioctl_wr | dl_wr_pend) & ~|dl_hold;
wire dl_refresh = dl_rfs[1] | dl_idle_rfs;
wire [24:0] cart_addr_download = ioctl_addr - 10'd512;
always @(posedge clk_sys) begin
	dl_rfs <= {dl_rfs[0], cart_download & ioctl_wr & ~|dl_hold};
	dl_idle_rfs <= 0;
	if (|dl_hold) dl_hold <= dl_hold - 1'd1;
	if (~cart_download | ioctl_wr) dl_idle <= 0;
	else begin
		dl_idle <= dl_idle + 1'd1;
		if (&dl_idle) begin dl_idle_rfs <= 1; dl_hold <= 3; end
	end
	if (ioctl_wr & |dl_hold) dl_wr_pend <= 1;
	else if (dl_wr) dl_wr_pend <= 0;
end
always @(posedge clk) begin
	if (ioctl_wr) begin sdram_download_addr <= cart_addr_download[23:0]; sdram_download_data <= ioctl_dout; end
	sdram_download_wr <= dl_wr;
	sdram_download_en <= cart_download;
end
wire mem_fill_we = clearing_ram & ~mem_fill_wait;

wire [23:0] addr0 = sdram_download_en ? sdram_download_addr : c_addr0;
wire [15:0] din0  = sdram_download_en ? sdram_download_data : c_din0;
wire rd0   = sdram_download_en ? dl_refresh : clearing_ram ? 1'b0 : c_rd0;
wire wr0   = sdram_download_en ? sdram_download_wr : c_wr0;
wire word0 = sdram_download_en | c_word0;
wire [23:0] addr1 = clearing_ram ? {14'd0, mem_fill_addr} : c_addr1;
wire [15:0] din1  = clearing_ram ? {8'h00, mem_fill_addr[7:0] ^ 8'h99} : {8'h00, c_din1};
wire rd1   = clearing_ram ? 1'b0 : c_rd1;
wire wr1   = clearing_ram ? mem_fill_we : c_wr1;
wire rfs1  = sdram_download_en ? dl_refresh : clearing_ram ? 1'b0 : c_rfs1;

// S-B: B sees the strobes one clk_mem later
reg [4:0] sbq = 0;
always @(posedge clk) sbq <= {rd0, wr0, rd1, wr1, rfs1};
wire b_rd0 = SB ? sbq[4] : rd0, b_wr0 = SB ? sbq[3] : wr0, b_rd1 = SB ? sbq[2] : rd1, b_wr1 = SB ? sbq[1] : wr1;
wire b_rfs1 = SB ? sbq[0] : rfs1;

// ---- the two controllers and their chips ----
wire [15:0] A_dq, B_dq, A_d0, B_d0, A_d1, B_d1, A_sd, B_sd;
wire [12:0] A_a, B_a; wire [1:0] A_ba, B_ba;
wire A_ml, A_mh, A_cs, A_we, A_ras, A_cas, A_clk, A_cke, A_sr, B_ml, B_mh, B_cs, B_we, B_ras, B_cas, B_clk, B_cke, B_sr;
sdram_a A (.SDRAM_DQ(A_dq), .SDRAM_A(A_a), .SDRAM_DQML(A_ml), .SDRAM_DQMH(A_mh), .SDRAM_BA(A_ba), .SDRAM_nCS(A_cs),
	.SDRAM_nWE(A_we), .SDRAM_nRAS(A_ras), .SDRAM_nCAS(A_cas), .SDRAM_CLK(A_clk), .SDRAM_CKE(A_cke), .init(init), .clk(clk),
	.addr0(addr0), .din0(din0), .dout0(A_d0), .wr0(wr0), .rd0(rd0), .word0(word0),
	.addr1(addr1), .din1(din1), .dout1(A_d1), .wr1(wr1), .rd1(rd1), .rfs1(rfs1), .word1(1'b0),
	.sni_addr(sni_addr), .sni_din(sni_din), .sni_dout(A_sd), .sni_wr_req(sni_wr_req), .sni_rd_req(sni_rd_req),
	.sni_word(sni_word), .sni_ready(A_sr));
sdram_b B (.SDRAM_DQ(B_dq), .SDRAM_A(B_a), .SDRAM_DQML(B_ml), .SDRAM_DQMH(B_mh), .SDRAM_BA(B_ba), .SDRAM_nCS(B_cs),
	.SDRAM_nWE(B_we), .SDRAM_nRAS(B_ras), .SDRAM_nCAS(B_cas), .SDRAM_CLK(B_clk), .SDRAM_CKE(B_cke), .init(init), .clk(clk),
	.clk_ph(clk_ph),
	.addr0(addr0), .din0(din0), .dout0(B_d0), .wr0(b_wr0), .rd0(b_rd0), .word0(word0),
	.addr1(addr1), .din1(din1), .dout1(B_d1), .wr1(b_wr1), .rd1(b_rd1), .rfs1(b_rfs1), .word1(1'b0),
	.sni_addr(sni_addr), .sni_din(sni_din), .sni_dout(B_sd), .sni_wr_req(sni_wr_req), .sni_rd_req(sni_rd_req),
	.sni_word(sni_word), .sni_ready(B_sr));
// the chip's clock pin is 1 ns after the FPGA's (as de25-bench nesctl-tester)
reg A_cc = 0, B_cc = 0;
always @(A_clk) A_cc <= #1000 A_clk;
always @(B_clk) B_cc <= #1000 B_clk;
snes_sdram_model #(.SEED(SEED), .NO_TRAS_LOCKOUT(NOLOCK)) A_m (.clk(A_cc), .a(A_a), .ba(A_ba), .ncs(A_cs), .nras(A_ras),
	.ncas(A_cas), .nwe(A_we), .dqml(A_ml), .dqmh(A_mh), .dq(A_dq));
snes_sdram_model #(.SEED(SEED), .NO_TRAS_LOCKOUT(NOLOCK)) B_m (.clk(B_cc), .a(B_a), .ba(B_ba), .ncs(B_cs), .nras(B_ras),
	.ncas(B_cas), .nwe(B_we), .dqml(B_ml), .dqmh(B_mh), .dq(B_dq));

// ---- request count ----
integer n = 0, n_rd0 = 0, n_wr0 = 0, n_rd1 = 0, n_wr1 = 0, n_sni = 0, n_pair = 0, n_dl = 0, n_clr = 0, n_rfsw = 0;
reg p_rd0 = 0, p_wr0 = 0, p_rd1 = 0, p_wr1 = 0, p_snr = 0, p_snw = 0;
integer last_rq0 = -100, n_sbdl = 0, dl_clr = 0; reg dl_seen = 0;
// S-B: a download strobe whose address changes in the clk_mem after it; B's addr[0] then differs until the next ch0 read
reg [23:0] A_addr0_d = 0; reg rd0_edge_d = 0;
always @(posedge clk) if (SB) begin
	if (sdram_download_en && rd0_edge_d && addr0 != A_addr0_d) begin dl_seen <= 1; n_sbdl = n_sbdl + 1; end
	// until a CPU ch0 request after the download has its word out (M8)
	if (dl_clr == 1) dl_seen <= 0;
	if (dl_clr > 0) dl_clr = dl_clr - 1;
	if (dl_seen && dl_clr == 0 && !sdram_download_en && (rd0 & !p_rd0 | wr0 & !p_wr0) && !rfs1) dl_clr = 9;
	rd0_edge_d <= rd0 & !p_rd0; A_addr0_d <= addr0;
end
always @(posedge clk) begin
	p_rd0 <= rd0; p_wr0 <= wr0; p_rd1 <= rd1; p_wr1 <= wr1; p_snr <= sni_rd_req; p_snw <= sni_wr_req;
	n = n + (rd0 & !p_rd0) + (wr0 & !p_wr0) + (rd1 & !p_rd1) + (wr1 & !p_wr1) + (sni_rd_req & !p_snr) + (sni_wr_req & !p_snw);
	n_rd0 = n_rd0 + (rd0 & !p_rd0); n_wr0 = n_wr0 + (wr0 & !p_wr0); n_rd1 = n_rd1 + (rd1 & !p_rd1);
	n_wr1 = n_wr1 + (wr1 & !p_wr1); n_sni = n_sni + (sni_rd_req & !p_snr) + (sni_wr_req & !p_snw);
	if ((rd0 & !p_rd0 | wr0 & !p_wr0) & (rd1 & !p_rd1 | wr1 & !p_wr1)) n_pair = n_pair + 1;
	if (rd0 & !p_rd0 | wr0 & !p_wr0) last_rq0 = cyc - 1;
end

// ---- comparison ----
integer errs = 0, cmp = 0, skipped = 0;
task diff(input [8*16-1:0] what);
	begin
		errs = errs + 1;
		if (errs < 10) $display("DIFF %0s at clk_mem edge %0d (t=%0t): A pins %b%b%b%b a %h ba %h dq %h dqm %b%b d0 %h d1 %h sni %h/%b | B %b%b%b%b a %h ba %h dq %h dqm %b%b d0 %h d1 %h sni %h/%b",
			what, cyc, $time, A_cs, A_ras, A_cas, A_we, A_a, A_ba, A_dq, A_mh, A_ml, A_d0, A_d1, A_sd, A_sr,
			B_cs, B_ras, B_cas, B_we, B_a, B_ba, B_dq, B_mh, B_ml, B_d0, B_d1, B_sd, B_sr);
		if (STRICT) begin $display("FAIL"); $finish; end
	end
endtask
// MODE 0: a quarter clk_mem after each edge of clk_mem, everything settled
always @(clk) if (MODE == 0) begin
	#(T/4);
	cmp = cmp + 1;
	if ({A_cs, A_ras, A_cas, A_we, A_a, A_ba, A_ml, A_mh, A_cke, A_clk} !== {B_cs, B_ras, B_cas, B_we, B_a, B_ba, B_ml, B_mh, B_cke, B_clk}
	    || A_dq !== B_dq) diff("pins");
	else if (A_d0 !== B_d0 || A_d1 !== B_d1 || A_sd !== B_sd || A_sr !== B_sr) diff("outputs");
end
// MODE 1: at each clk_sys edge, before it (what a clk_sys register samples)
integer late_m10 = -1, sb_lane = 0, sb_dl = 0;
always @(posedge clk) if (MODE == 1 && !init && cyc > 4000 && (phs == 0 || phs == 2)) begin
	cmp = cmp + 1;
	// S-B: word[0] loads at M2, not M1, so at the falling edge M2 the stale word's byte-lane select can differ
	if (A_d0 !== B_d0 && SB && phs == 2 && cyc - last_rq0 == 2 && A.dout_temp_0 === B.dout_temp_0) sb_lane = sb_lane + 1;
	// S-B in a download: the download address register loads one clk_mem after an idle refresh's strobe
	else if (A_d0 !== B_d0 && SB && (sdram_download_en || dl_seen)) sb_dl = sb_dl + 1;
	else if (A_d0 !== B_d0) diff("dout0");
	if (A_d1 !== B_d1) begin
		if (LATE && cyc == late_m10) skipped = skipped + 1;
		else diff("dout1");
	end
end

// ---- (h) and (g): the clk_mem edges at which dout0's sources change, per ch0 read ----
reg [15:0] A_rb, B_rb, A_db, B_db; reg A_nw, B_nw, B_w0;
reg [15:0] A_rb_p, B_rb_p, A_db_p, B_db_p; reg A_nw_p, B_nw_p, B_w0_p;
integer hA [0:2][0:1][1:12], hB [0:2][0:1][1:12];
integer rd_m0 = -100, rd_kind = 0, nlog [0:1];
integer sa2_bad = 0, sa2_bad_sel = 0, k, j, q, e;
initial for (k = 0; k < 3; k = k + 1) for (j = 0; j < 2; j = j + 1) for (q = 1; q <= 12; q = q + 1) begin hA[k][j][q] = 0; hB[k][j][q] = 0; end
initial begin nlog[0] = 0; nlog[1] = 0; end
always @(posedge clk) begin
	e = cyc;
	#(T/4);
	A_rb = A.rbuf; A_db = A.dout_buf[0]; A_nw = A.data_read0_new;
	B_rb = B.rbuf; B_db = B.dout_buf[0]; B_nw = B.data_read0_new; B_w0 = B.word[0];
	if (e - rd_m0 >= 1 && e - rd_m0 <= 12 && MODE != 2) begin
		q = e - rd_m0;
		if (A_rb !== A_rb_p) hA[0][rd_kind][q] = hA[0][rd_kind][q] + 1;
		if (A_nw !== A_nw_p) hA[1][rd_kind][q] = hA[1][rd_kind][q] + 1;
		if (A_db !== A_db_p) hA[2][rd_kind][q] = hA[2][rd_kind][q] + 1;
		if (B_rb !== B_rb_p) hB[0][rd_kind][q] = hB[0][rd_kind][q] + 1;
		if (B_nw !== B_nw_p) hB[1][rd_kind][q] = hB[1][rd_kind][q] + 1;
		if (B_db !== B_db_p) hB[2][rd_kind][q] = hB[2][rd_kind][q] + 1;
	end
	// this edge is one clk_mem before a clk_sys rising edge (phs was 3 at it)
	if (SA2 && MODE == 1 && !init && e > 4000 && e % 4 == 3) begin
		if (B_rb !== B_rb_p || B_nw !== B_nw_p || B_db !== B_db_p || B_w0 !== B_w0_p) begin
			sa2_bad = sa2_bad + 1;
			if (sa2_bad < 5) $display("S-A2: a source of dout0 changed one clk_mem before a clk_sys edge, clk_mem edge %0d", e);
		end
		if (B_nw !== B_nw_p || (B_nw ? B_rb !== B_rb_p : B_db !== B_db_p)) sa2_bad_sel = sa2_bad_sel + 1;
	end
	A_rb_p = A_rb; A_db_p = A_db; A_nw_p = A_nw; B_rb_p = B_rb; B_db_p = B_db; B_nw_p = B_nw; B_w0_p = B_w0;
end

// ---- data check (MODE 1): at M8 each controller's dout0 is the word its chip held at the request ----
integer chk = 0, bad_a = 0, bad_b = 0, chk1 = 0, bad1_a = 0, bad1_b = 0;
reg [15:0] exp0, exp1; integer m8 = -1, m12 = -1; reg e0_ok = 0, e1_ok = 0;
function [15:0] lane(input [15:0] w, input a0, input wd); lane = (a0 && !wd) ? {w[15:8], w[15:8]} : w; endfunction
always @(posedge clk) if (MODE == 1) begin
	if (cyc == m8 && e0_ok) begin
		chk = chk + 1;
		if (A_d0 !== exp0) begin bad_a = bad_a + 1; if (bad_a < 4) $display("A dout0 %h, chip word %h (edge %0d)", A_d0, exp0, cyc); end
		if (B_d0 !== exp0) begin bad_b = bad_b + 1; if (bad_b < 4) $display("B dout0 %h, chip word %h (edge %0d)", B_d0, exp0, cyc); end
	end
	if (cyc == m12 && e1_ok) begin
		chk1 = chk1 + 1;
		if (A_d1 !== exp1) bad1_a = bad1_a + 1;
		if (B_d1 !== exp1) bad1_b = bad1_b + 1;
	end
end

// ---- stimulus ----
// launch on a clk_mem edge of phase p (0 = clk_sys rising); everything below changes with <= at that edge
task at_phase(input integer p); begin @(posedge clk); while (phs != p) @(posedge clk); end endtask
task sys(input integer k); begin repeat (k) at_phase(0); end endtask
reg [23:0] last0 = 0;
function [23:0] a0new(input integer d); begin a0new = rnd(0) & 24'hFFFFFF; end endfunction

// one ch0 read at this clk_sys edge (rd0 high for one clk_sys), optionally paired with a ch1 read or write
integer pair_wr = 0, last_ch1 = -100;   // ch1 requests at least 6 clk_sys apart, as the S-CPU's and DMA's
task ch0_read(input [23:0] ad, input integer with1, input integer sysk);
	begin
		if (with1 != 0 && cyc - last_ch1 < 24) with1 = 0;
		if (with1 != 0) last_ch1 = cyc;
		c_addr0 <= ad; c_word0 <= rnd(0) & 1; c_rd0 <= 1; last0 <= ad;
		if (MODE == 1 && ad[23:1] != A.addr[0][23:1]) begin
			rd_m0 = cyc; rd_kind = (with1 == 1); nlog[rd_kind] = nlog[rd_kind] + 1;
			m8 = cyc + 8; e0_ok = 1; exp0 = A_m.peek({1'b0, ad[23]}, ad[13:1], ad[22:14]);
		end else e0_ok = 0;
		if (with1 == 1) begin
			c_addr1 <= {7'd0, rnd(0) & 17'h1FFFF}; c_rd1 <= 1;
		end else if (with1 == 2) begin
			c_addr1 <= {7'd0, rnd(0) & 17'h1FFFF}; c_din1 <= rnd(0); c_wr1 <= 1;
		end
		at_phase(0);
		if (MODE == 1 && e0_ok) exp0 = lane(exp0, ad[0], c_word0);
		if (with1 == 1) begin
			// cyc is M4 here: the word clk_sys registers can use from M12
			m12 = cyc + 8; e1_ok = 1; late_m10 = cyc + 6;
			exp1 = lane(A_m.peek({1'b1, c_addr1[23]}, c_addr1[13:1], c_addr1[22:14]), c_addr1[0], 1'b0);
		end
		c_rd0 <= 0; c_rd1 <= 0; c_wr1 <= 0;
		if (sysk > 1) sys(sysk - 1);
	end
endtask
task ch1_only(input integer wr, input integer sysk);
	begin
		while (cyc - last_ch1 < 24) begin sys(1); sysk = sysk - 1; end
		last_ch1 = cyc;
		c_addr1 <= {7'd0, rnd(0) & 17'h1FFFF}; c_din1 <= rnd(0);
		if (wr) c_wr1 <= 1; else c_rd1 <= 1;
		at_phase(0);
		if (!wr) begin
			m12 = cyc + 8; e1_ok = 1; late_m10 = cyc + 6;
			exp1 = lane(A_m.peek({1'b1, c_addr1[23]}, c_addr1[13:1], c_addr1[22:14]), c_addr1[0], 1'b0);
		end
		c_rd1 <= 0; c_wr1 <= 0;
		if (sysk > 1) sys(sysk - 1);
	end
endtask

integer seg, len, i, g, w;
task seg_cpu;  // S-CPU cycles of 6, 8 or 12 clk_sys: ROM read, WRAM read or write, DMA ROM -> $2180, ROM writes
	begin
		len = 20 + rnd(0) % 200;
		for (i = 0; i < len; i = i + 1) begin
			g = rnd(0) % 3; g = g == 0 ? 6 : g == 1 ? 8 : 12;
			w = rnd(0) % 100;
			if (w < 40) ch0_read((rnd(0) % 4 == 0) ? last0 : a0new(0), 0, g);
			else if (w < 55) ch1_only(0, g);
			else if (w < 65) ch1_only(1, g);
			else if (w < 78) ch0_read(a0new(0), 2, g);   // DMA ROM -> WRAM through $2180
			else if (w < 90) ch0_read(a0new(0), 1, g);   // a ROM read and a WRAM read on one edge
			else if (w < 95) begin                         // a write to cart SDRAM (BS-X PSRAM, savestate handler)
				c_addr0 <= a0new(0); c_din0 <= rnd(0); c_word0 <= rnd(0) & 1; c_wr0 <= 1;
				at_phase(0); c_wr0 <= 0; sys(g - 1);
			end
			else sys(g);
		end
	end
endtask
task seg_sa1;  // SA-1: a ROM read every 2 clk_sys on new words, ch1 every 8
	begin
		len = 50 + rnd(0) % 400;
		for (i = 0; i < len; i = i + 1) begin
			if (i % 4 == 0 && rnd(0) % 2) ch0_read(a0new(0), (rnd(0) % 2) ? 1 : 2, 2);
			else ch0_read((rnd(0) % 8 == 0) ? last0 : a0new(0), 0, 2);
		end
	end
endtask
task seg_refresh;  // the S-CPU's refresh window: 40 clk_sys of rfs1 with the ROM word repeating
	begin
		c_rfs1 <= 1;
		for (i = 0; i < 10; i = i + 1) ch0_read(last0, 0, 4);
		c_rfs1 <= 0;
		n_rfsw = n_rfsw + 1;
	end
endtask
task seg_download;  // a cart download, GAP 4 or 6, with pauses (3ac236a's idle refresh)
	begin
		g = (rnd(0) % 2) ? 4 : 6;
		len = 100 + rnd(0) % 1500;
		cart_download <= 1; ioctl_addr <= 0; sys(4);
		for (i = 0; i < len; i = i + 1) begin
			ioctl_wr <= 1; ioctl_dout <= rnd(0); at_phase(0); ioctl_wr <= 0; ioctl_addr <= ioctl_addr + 2;
			if (rnd(0) % 200 == 0) sys(60 + rnd(0) % 100); else sys(g - 1);
		end
		sys(8); cart_download <= 0; sys(4);
		n_dl = n_dl + 1;
	end
endtask
task seg_clear;  // the WRAM clear after a download (scaled down to 1024 words)
	begin
		clearing_ram <= 1; mem_fill_addr <= 0; mem_fill_wait <= 0;
		repeat (2048) begin at_phase(0); mem_fill_wait <= ~mem_fill_wait; if (mem_fill_wait) mem_fill_addr <= mem_fill_addr + 1'b1; end
		at_phase(0); clearing_ram <= 0; mem_fill_addr <= 0; mem_fill_wait <= 0; sys(2);
		last_ch1 = cyc;
		n_clr = n_clr + 1;
	end
endtask
task seg_random;  // MODE 0 only: any strobe at any clk_mem edge, SNI included
	begin
		len = 100 + rnd(0) % 1000;
		for (i = 0; i < len; i = i + 1) begin
			@(posedge clk);
			w = rnd(0);
			if (w[3:0] == 0) begin c_rd0 <= ~c_rd0; if (!c_rd0) begin c_addr0 <= w[4] ? last0 : a0new(0); c_word0 <= w[5]; end end
			if (w[8:4] == 0) begin c_wr0 <= ~c_wr0; c_addr0 <= a0new(0); c_din0 <= rnd(0); end
			if (w[12:8] == 1) c_rd1 <= ~c_rd1;
			if (w[12:8] == 2) c_wr1 <= ~c_wr1;
			if (w[12:8] == 3) begin c_addr1 <= {7'd0, rnd(0) & 17'h1FFFF}; c_din1 <= rnd(0); end
			if (w[19:13] == 0) c_rfs1 <= ~c_rfs1;
			if (w[26:20] == 0) begin sni_rd_req <= ~sni_rd_req; sni_addr <= rnd(0); end
			if (w[26:20] == 1) begin sni_wr_req <= ~sni_wr_req; sni_addr <= rnd(0); sni_din <= rnd(0); sni_word <= rnd(0) & 1; end
		end
		c_rd0 <= 0; c_wr0 <= 0; c_rd1 <= 0; c_wr1 <= 0; c_rfs1 <= 0; sni_rd_req <= 0; sni_wr_req <= 0; sys(4);
	end
endtask
task seg_sni;  // MODE 0: SNI reads and writes among CPU traffic
	begin
		len = 10 + rnd(0) % 40;
		for (i = 0; i < len; i = i + 1) begin
			sni_addr <= rnd(0); sni_din <= rnd(0); sni_word <= rnd(0) & 1;
			if (rnd(0) % 2) sni_rd_req <= 1; else sni_wr_req <= 1;
			sys(1); sni_rd_req <= 0; sni_wr_req <= 0;
			ch0_read(a0new(0), rnd(0) % 3, 6);
		end
	end
endtask

// ---- MODE 2: every register of a controller X, then an init pulse ----
task allx_a; begin
	A.init_state = 'x; A.mode = 'x; A.init_done = 'x; A.st_num = 'x; A.addr[0] = 'x; A.addr[1] = 'x; A.din[0] = 'x; A.din[1] = 'x;
	A.word[0] = 'x; A.word[1] = 'x; A.read[0] = 'x; A.read[1] = 'x; A.write[0] = 'x; A.write[1] = 'x; A.is_sni[0] = 'x; A.is_sni[1] = 'x;
	A.rfs = 'x; A.sni_rd_pending_ = 'x; A.sni_wr_pending_ = 'x; A.old_rd0 = 'x; A.old_rd1 = 'x; A.old_wr0 = 'x; A.old_wr1 = 'x;
	A.old_sni_rd = 'x; A.old_sni_wr = 'x; A.sni_ready = 'x; A.rbuf = 'x; A.dout_buf[0] = 'x; A.dout_buf[1] = 'x; A.sni_dout_buf = 'x;
	A.data_read0_new = 'x; A.SDRAM_A = 'x; A.SDRAM_BA = 'x; A.SDRAM_nRAS = 'x; A.SDRAM_nCAS = 'x; A.SDRAM_nWE = 'x;
	A.SDRAM_nCS = 'x; A.dq_r = 'x;
end endtask
task allx_b; begin
	B.init_state = 'x; B.mode = 'x; B.init_done = 'x; B.st_num = 'x; B.addr[0] = 'x; B.addr[1] = 'x; B.din[0] = 'x; B.din[1] = 'x;
	B.word[0] = 'x; B.word[1] = 'x; B.read[0] = 'x; B.read[1] = 'x; B.write[0] = 'x; B.write[1] = 'x; B.is_sni[0] = 'x; B.is_sni[1] = 'x;
	B.rfs = 'x; B.sni_rd_pending_ = 'x; B.sni_wr_pending_ = 'x; B.old_rd0 = 'x; B.old_rd1 = 'x; B.old_wr0 = 'x; B.old_wr1 = 'x;
	B.old_sni_rd = 'x; B.old_sni_wr = 'x; B.sni_ready = 'x; B.rbuf = 'x; B.dout_buf[0] = 'x; B.dout_buf[1] = 'x; B.sni_dout_buf = 'x;
	B.data_read0_new = 'x; B.SDRAM_A = 'x; B.SDRAM_BA = 'x; B.SDRAM_nRAS = 'x; B.SDRAM_nCAS = 'x; B.SDRAM_nWE = 'x;
	B.SDRAM_nCS = 'x; B.dq_out = 'x; B.dq_oe = 'x; B.reset = 'x; B.init_old = 'x;
	B.state1 = rnd(0); B.state2 = rnd(0); B.state3 = rnd(0); B.state4 = rnd(0); // the script's Icarus form
end endtask

integer m2_ok = 0, m2_bad = 0, t_done_a = -1, t_done_b = -1;
always @(posedge clk) begin
	if (A.init_done === 1'b1 && t_done_a < 0) t_done_a = cyc;
	if (B.init_done === 1'b1 && t_done_b < 0) t_done_b = cyc;
end

integer wi, mdiff;
initial begin
	if (MODE == 2) begin
		#1; allx_a; allx_b;
		init <= 1; repeat (3) @(posedge clk); init <= 0;   // SNES.sv: !locked through two clk_mem flops
		repeat (400) @(posedge clk);
		at_phase(0);
		$display("init: B (DE25) init_done %b at clk_mem edge %0d; A (DE10 text, the same X start) init_done %b",
			B.init_done, t_done_b, A.init_done);
		B_m.report("B");
		// then B works: writes, then reads of the same words through ch0 and ch1
		for (i = 0; i < 200; i = i + 1) begin
			c_addr0 <= {i[0], 14'd0, i[7:1], 2'b00}; c_din0 <= i * 16'h0101 + 16'h1234; c_word0 <= 1; c_wr0 <= 1;
			at_phase(0); c_wr0 <= 0; sys(7);
		end
		for (i = 0; i < 200; i = i + 1) begin
			c_addr0 <= {i[0], 14'd0, i[7:1], 2'b00}; c_word0 <= 1; c_rd0 <= 1; at_phase(0); c_rd0 <= 0;
			repeat (8) @(posedge clk);
			if (B_d0 === i * 16'h0101 + 16'h1234) m2_ok = m2_ok + 1; else m2_bad = m2_bad + 1;
			sys(6);
		end
		$display("init: after it, %0d of 200 words written and read back through ch0, %0d wrong", m2_ok, m2_bad);
		if (B.init_done === 1'b1 && B_m.n_mode >= 1 && B_m.cl == 2 && B_m.n_pre >= 1 && m2_bad == 0 && m2_ok == 200)
			$display("PASS"); else $display("FAIL");
		$finish;
	end
	init <= 0;
	repeat (4000) @(posedge clk);   // power-up init (reset counter 31 frames)
	at_phase(0);
	while (n < N) begin
		seg = rnd(0) % 100;
		if (TRACE) $display("seg %0d at edge %0d t=%0t", seg, cyc, $time);
		if (seg < 30) seg_cpu;
		else if (seg < 52) seg_sa1;
		else if (seg < 68) seg_refresh;
		else if (seg < 70) seg_download;
		else if (seg < 71) seg_clear;
		else if (seg < 88 && MODE == 0) seg_random;
		else if (seg < 100 && MODE == 0) seg_sni;
		else seg_cpu;
	end
	sys(40);
	mdiff = 0;
	for (wi = 0; wi < A_m.nwlog; wi = wi + 1) if (A_m.mem[A_m.wlog[wi]] !== B_m.mem[A_m.wlog[wi]]) mdiff = mdiff + 1;
	for (wi = 0; wi < B_m.nwlog; wi = wi + 1) if (A_m.mem[B_m.wlog[wi]] !== B_m.mem[B_m.wlog[wi]]) mdiff = mdiff + 1;
	$display("requests %0d (rd0 %0d wr0 %0d rd1 %0d wr1 %0d sni %0d; ch0+ch1 on one edge %0d; downloads %0d, clears %0d, refresh windows %0d)",
		n, n_rd0, n_wr0, n_rd1, n_wr1, n_sni, n_pair, n_dl, n_clr, n_rfsw);
	$display("clk_mem edges %0d, comparisons %0d, differences %0d, skipped (late dout1 at M10) %0d", cyc, cmp, errs, skipped);
	$display("written words %0d / %0d, final memory differences %0d", A_m.nwlog, B_m.nwlog, mdiff);
	if (MODE == 1) $display("data: ch0 reads checked at M8 %0d, A wrong %0d, B wrong %0d; ch1 reads at M12 %0d, A wrong %0d, B wrong %0d",
		chk, bad_a, bad_b, chk1, bad1_a, bad1_b);
	if (SB) $display("S-B: dout0 differs at the falling clk_sys edge M2 after a ch0 request, in the byte-lane select of the word it held: %0d; during or after a download whose idle refresh met a new address: %0d (%0d such refreshes)", sb_lane, sb_dl, n_sbdl);
	if (SA2) $display("S-A2: dout0 source changes one clk_mem before a clk_sys rising edge: %0d (on the selected source: %0d)", sa2_bad, sa2_bad_sel);
	A_m.report("A");
	B_m.report("B");
	for (j = 0; j < 2; j = j + 1) begin
		$display("edges (M1..M12) at which each changes, %0s ch0 reads (%0d):", j ? "with a ch1 read" : "other", nlog[j]);
		for (k = 0; k < 3; k = k + 1) begin
			$write("  A %-15s", k == 0 ? "rbuf" : k == 1 ? "data_read0_new" : "dout_buf[0]");
			for (q = 1; q <= 12; q = q + 1) if (hA[k][j][q]) $write(" M%0d:%0d", q, hA[k][j][q]);
			$write("\n  B %-15s", k == 0 ? "rbuf" : k == 1 ? "data_read0_new" : "dout_buf[0]");
			for (q = 1; q <= 12; q = q + 1) if (hB[k][j][q]) $write(" M%0d:%0d", q, hB[k][j][q]);
			$write("\n");
		end
	end
	if (errs == 0 && mdiff == 0 && (MODE != 1 || (bad_a == 0 && bad_b == 0 && bad1_a == 0 && bad1_b == 0 && chk > 0))
	    && (!SA2 || sa2_bad == 0)) $display("PASS"); else $display("FAIL");
	$finish;
end
endmodule

// Cyclone V's altddio_out for the DE10 text's SDRAM_CLK (datain_h 0, datain_l 1: the clock inverted), unless the
// script is given Intel's altera_mf.v
`ifndef SNES_TB_ALTERA_MF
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
