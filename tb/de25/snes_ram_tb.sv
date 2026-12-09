// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of de25/rtl/snes_ram_a5.* (run by tb/de25/snes_ram.sh): each site shape's DE25 entity against Intel's model
// of its DE10 original, on random traffic with forced collisions. Prints "PASS <case> <compares>" or "FAIL".
`timescale 1ns/1ps

// --- The DE10 originals, as rtl/bram.vhd, rtl/mlab.vhd and rtl/chip/CX4/cx4cache.vhd set altsyncram/altdpram ---
module ref_sp #(parameter AW = 8, DW = 8, NW = 2**AW, INIT = "UNUSED") (
	input clk, input [AW-1:0] a, input [DW-1:0] d, input we, output [DW-1:0] q);
	altsyncram #(.clock_enable_input_a("BYPASS"), .clock_enable_output_a("BYPASS"),
		.intended_device_family("Cyclone V"), .lpm_type("altsyncram"), .numwords_a(NW), .operation_mode("SINGLE_PORT"),
		.outdata_aclr_a("NONE"), .outdata_reg_a("UNREGISTERED"), .power_up_uninitialized("FALSE"),
		.read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"), .init_file(INIT), .widthad_a(AW), .width_a(DW),
		.width_byteena_a(1))
	r(.address_a(a), .clock0(clk), .data_a(d), .wren_a(we), .q_a(q));
endmodule

module ref_dp #(parameter AWA = 8, DWA = 8, AWB = 8, DWB = 8, INIT = "UNUSED") (
	input clk0, clk1, input [AWA-1:0] aa, input [DWA-1:0] da, input wa, output [DWA-1:0] qa,
	input [AWB-1:0] ab, input [DWB-1:0] db, input wb, output [DWB-1:0] qb);
	altsyncram #(.address_reg_b("CLOCK1"), .clock_enable_input_a("NORMAL"), .clock_enable_input_b("NORMAL"),
		.clock_enable_output_a("BYPASS"), .clock_enable_output_b("BYPASS"), .indata_reg_b("CLOCK1"),
		.intended_device_family("Cyclone V"), .lpm_type("altsyncram"), .numwords_a(2**AWA), .numwords_b(2**AWB),
		.operation_mode("BIDIR_DUAL_PORT"), .outdata_aclr_a("NONE"), .outdata_aclr_b("NONE"),
		.outdata_reg_a("UNREGISTERED"), .outdata_reg_b("UNREGISTERED"), .power_up_uninitialized("FALSE"),
		.read_during_write_mode_port_a("NEW_DATA_NO_NBE_READ"), .read_during_write_mode_port_b("NEW_DATA_NO_NBE_READ"),
		.init_file(INIT), .widthad_a(AWA), .widthad_b(AWB), .width_a(DWA), .width_b(DWB), .width_byteena_a(1),
		.width_byteena_b(1), .wrcontrol_wraddress_reg_b("CLOCK1"))
	r(.address_a(aa), .address_b(ab), .clock0(clk0), .clock1(clk1), .clocken0(1'b1), .clocken1(1'b1), .data_a(da),
	  .data_b(db), .wren_a(wa), .wren_b(wb), .q_a(qa), .q_b(qb));
endmodule

module ref_mlab #(parameter AW = 5, DW = 8) (
	input clk, input we, input [DW-1:0] d, input [AW-1:0] wa, input [AW-1:0] ra, output [DW-1:0] q);
	altdpram #(.indata_aclr("OFF"), .indata_reg("INCLOCK"), .intended_device_family("Cyclone V"),
		.lpm_type("altdpram"), .outdata_aclr("OFF"), .outdata_reg("UNREGISTERED"), .ram_block_type("MLAB"),
		.rdaddress_aclr("OFF"), .rdaddress_reg("UNREGISTERED"), .rdcontrol_aclr("OFF"), .rdcontrol_reg("UNREGISTERED"),
		.read_during_write_mode_mixed_ports("CONSTRAINED_DONT_CARE"), .width(DW), .widthad(AW), .width_byteena(1),
		.wraddress_aclr("OFF"), .wraddress_reg("INCLOCK"), .wrcontrol_aclr("OFF"), .wrcontrol_reg("INCLOCK"))
	r(.data(d), .outclock(clk), .rdaddress(ra), .wren(we), .inclock(clk), .wraddress(wa), .q(q));
endmodule

// --- bookkeeping ---
module tally;
	integer cmp = 0, old_cmp = 0, skip = 0, err = 0, nz = 0;
	task automatic check(input string name, input [63:0] got, input [63:0] want, input integer w);
		cmp = cmp + 1;
		if ((want & ((64'd1 << w) - 1)) != 0) nz = nz + 1;
		if ((got & ((64'd1 << w) - 1)) !== (want & ((64'd1 << w) - 1))) begin
			err = err + 1;
			if (err <= 5) $display("%t %s: got %h want %h", $time, name, got, want);
		end
	endtask
endmodule

// A random address that hits a small hot set half the time, so collisions are frequent.
function automatic [31:0] raddr(input integer aw, input [31:0] hot, input integer lim);
	reg [31:0] r;
	r = ($urandom % 2) ? (hot + ($urandom % 4)) : $urandom;
	r = r & ((32'd1 << aw) - 1);
	if (lim > 0) r = r % lim;
	raddr = r;
endfunction

// --- F1 / F1i: one port (DUT and reference share the stimulus) ---
module c_sp #(parameter string NAME = "", parameter AW = 8, DW = 8, NW = 2**AW) (
	input clk, input [31:0] NC, output reg [AW-1:0] a = 0, output reg [DW-1:0] d = 0, output reg we = 0,
	input [DW-1:0] q_dut, input [DW-1:0] q_ref, output reg done = 0);
	tally t();
	integer n = 0; reg [31:0] hot = 0;
	always @(posedge clk) if (!done) begin
		if (n % 64 == 0) hot = $urandom;
		a  <= raddr(AW, hot, NW);
		d  <= $urandom;
		we <= ($urandom % 8) < 2;
		n = n + 1;
	end
	always @(negedge clk) if (n > 1 && !done) begin
		t.check({NAME, ".q"}, q_dut, q_ref, DW);
		if (n >= NC) begin
			done <= 1;
			if (t.err == 0) $display("PASS %s %0d (%0d non-zero)", NAME, t.cmp, t.nz); else $display("FAIL %s %0d of %0d", NAME, t.err, t.cmp);
		end
	end
endmodule

// --- F2/F3/F4/F5: two ports on one clock, port A narrow. OLD: the cross-port read is checked for old data against
// a shadow copy; otherwise it is DONT_CARE (skipped). A word both ports wrote in one clock is unknown until rewritten.
module c_dp #(parameter string NAME = "", parameter AWA = 8, DWA = 8, AWB = 8, DWB = 8, OLD = 0, RO = 0) (
	input clk, input [31:0] NC,
	output reg [AWA-1:0] aa = 0, output reg [DWA-1:0] da = 0, output reg wa = 0,
	output reg [AWB-1:0] ab = 0, output reg [DWB-1:0] db = 0, output reg wb = 0,
	input [DWA-1:0] qa_dut, qa_ref, input [DWB-1:0] qb_dut, qb_ref, output reg done = 0);
	localparam R = DWB / DWA, LB = AWA - AWB;
	tally t();
	reg [DWA-1:0] sh [0:2**AWA-1];
	reg           poison [0:2**AWA-1];
	reg [DWA-1:0] ga; reg [DWB-1:0] gb; reg ca = 0, cb = 0, pa = 0, pb = 0, both = 0;
	integer n = 0, i; reg [31:0] hot = 0;
	initial for (i = 0; i < 2**AWA; i = i + 1) begin sh[i] = 0; poison[i] = 0; end
	always @(posedge clk) if (!done) begin
		// the shadow: reads before this edge's writes; the port's own write is new data
		both = wa && wb && (aa >> LB) == ab;
		ca = wb && !wa && (aa >> LB) == ab;
		cb = wa && !wb && (aa >> LB) == ab;
		pa = (poison[aa] && !wa) || both;
		pb = both;
		ga = wa ? da : sh[aa];
		for (i = 0; i < R; i = i + 1) begin
			gb[i*DWA +: DWA] = wb ? db[i*DWA +: DWA] : sh[(ab << LB) + i];
			if (poison[(ab << LB) + i] && !wb) pb = 1;
		end
		if (wa) begin sh[aa] = da; poison[aa] = 0; end
		if (wb) for (i = 0; i < R; i = i + 1) begin
			if (wa && aa == (ab << LB) + i) poison[aa] = 1;
			else begin sh[(ab << LB) + i] = db[i*DWA +: DWA]; poison[(ab << LB) + i] = 0; end
		end
		if (n % 64 == 0) hot = $urandom;
		aa <= raddr(AWA, hot << LB, 0);
		ab <= raddr(AWB, hot, 0);
		da <= $urandom; db <= {$urandom, $urandom};
		wa <= !RO && (($urandom % 8) < 3);
		wb <= !RO && (($urandom % 8) < 2);
		n = n + 1;
	end
	always @(negedge clk) if (n > 1 && !done) begin
		if (pa) t.skip = t.skip + 1;
		else if (!ca) t.check({NAME, ".q_a"}, qa_dut, qa_ref, DWA);
		else if (OLD) begin t.check({NAME, ".q_a old"}, qa_dut, ga, DWA); t.old_cmp = t.old_cmp + 1; end
		else t.skip = t.skip + 1;
		if (pb) t.skip = t.skip + 1;
		else if (!cb) t.check({NAME, ".q_b"}, qb_dut, qb_ref, DWB);
		else if (OLD) begin t.check({NAME, ".q_b old"}, qb_dut, gb, DWB); t.old_cmp = t.old_cmp + 1; end
		else t.skip = t.skip + 1;
		if (n >= NC) begin
			done <= 1;
			if (t.err == 0) $display("PASS %s %0d (%0d non-zero, %0d old-data, %0d skipped)", NAME, t.cmp, t.nz, t.old_cmp, t.skip);
			else $display("FAIL %s %0d of %0d", NAME, t.err, t.cmp);
		end
	end
endmodule

// --- F8: write registered on the clock, asynchronous read; q compared mid-cycle and just before each edge ---
module c_mlab #(parameter string NAME = "", parameter AW = 5, DW = 8) (
	input clk, input [31:0] NC, output reg we = 0, output reg [DW-1:0] d = 0, output reg [AW-1:0] wa = 0, output reg [AW-1:0] ra = 0,
	input [DW-1:0] q_dut, q_ref, output reg done = 0);
	tally t();
	integer n = 0; reg [31:0] hot = 0;
	always @(posedge clk) if (!done) begin
		if (n % 64 == 0) hot = $urandom;
		wa <= raddr(AW, hot, 0); ra <= ($urandom % 4) ? raddr(AW, hot, 0) : wa;
		d <= $urandom; we <= ($urandom % 8) < 3;
		n = n + 1;
	end
	always @(negedge clk) if (n > 1 && !done) begin
		t.check({NAME, ".q mid"}, q_dut, q_ref, DW);
		#4.9 t.check({NAME, ".q end"}, q_dut, q_ref, DW);
		if (n >= NC) begin
			done <= 1;
			if (t.err == 0) $display("PASS %s %0d (%0d non-zero)", NAME, t.cmp, t.nz); else $display("FAIL %s %0d of %0d", NAME, t.err, t.cmp);
		end
	end
endmodule

// --- F6/F7: port A on not clk, port B on clk. Collisions: same-port, cross-port half a cycle apart, both ports
// writing one address. q_a and q_b compared at each quarter of clk (q_a moves at falling, q_b at rising edges).
module c_x #(parameter string NAME = "", parameter AW = 9, DW = 8, AWR = 1) (
	input clk, input [31:0] NC,
	output reg [AW-1:0] aa = 0, output reg [DW-1:0] da = 0, output reg wa = 0,
	output reg [AW-1:0] ab = 0, output reg [DW-1:0] db = 0, output reg wb = 0,
	input [DW-1:0] qa_dut, qa_ref, qb_dut, qb_ref, output reg done = 0);
	tally t();
	integer n = 0, n_both = 0, n_cross = 0, n_wr = 0; reg [31:0] hot = 0; reg [AW-1:0] na;
	// everything launches at clk's rising edge, as in the core (CX4.vhd, GSU.vhd)
	always @(posedge clk) if (!done) begin
		if (wa && wb && aa == ab) n_both = n_both + 1;
		if ((wa || wb) && aa == ab) n_cross = n_cross + 1;
		if (wa || wb) n_wr = n_wr + 1;
		if (n % 32 == 0) hot = $urandom;
		na = raddr(AW, hot, 0);
		aa <= na;
		ab <= ($urandom % 3 == 0) ? na : raddr(AW, hot, 0);
		da <= $urandom; db <= $urandom;
		wa <= AWR && (($urandom % 8) < 3);
		wb <= ($urandom % 8) < 3;
		n = n + 1;
	end
	always @(posedge clk) if (n > 2 && !done) begin
		#2.5  t.check({NAME, ".q_a r+"}, qa_dut, qa_ref, DW); t.check({NAME, ".q_b r+"}, qb_dut, qb_ref, DW);
		#10   t.check({NAME, ".q_a f+"}, qa_dut, qa_ref, DW); t.check({NAME, ".q_b f+"}, qb_dut, qb_ref, DW);
		if (n >= NC) begin
			done <= 1;
			if (t.err == 0) $display("PASS %s %0d (%0d non-zero; clocks with a write %0d, one word on both ports %0d, both writing it %0d)",
				NAME, t.cmp, t.nz, n_wr, n_cross, n_both); else $display("FAIL %s %0d of %0d", NAME, t.err, t.cmp);
		end
	end
endmodule

module snes_ram_tb;
reg clk = 0, clk2x = 0;
// clk_sys-like 20 ns period; clk2x has a rising edge at each of clk's edges (one PLL, 0 ps)
always begin clk = 1; clk2x = 1; #5 clk2x = 0; #5 clk = 0; clk2x = 1; #5 clk2x = 0; #5; end

string sel = "all";
initial void'($value$plusargs("case=%s", sel));
function automatic bit on(input string name); on = (sel == "all" || sel == name); endfunction


// --- the cases: one per site shape (tb/de25/snes_ram_sites.py); dut_<case> is snes_ram.sh's GHDL netlist of it ---
`define EN(nm) reg en = 0; initial begin #17; en = on(nm); end wire c = clk & en; wire c2 = clk2x & en;

`define SP(nm, aw, dw, nw, init, cnt) \
	if (1) begin : nm \
		`EN(`"nm`") wire [aw-1:0] a; wire [dw-1:0] d, qd, qr; wire we, done; \
		dut_``nm dut(.clock(c), .address(a), .data(d), .enable(1'b1), .cs(1'b1), .wren(we), .q(qd)); \
		ref_sp #(.AW(aw), .DW(dw), .NW(nw), .INIT(init)) rf(.clk(c), .a(a), .d(d), .we(we), .q(qr)); \
		c_sp #(.NAME(`"nm`"), .AW(aw), .DW(dw), .NW(nw)) cs(.clk(c), .NC(cnt * scale / 100), .a(a), .d(d), .we(we), \
			.q_dut(qd), .q_ref(qr), .done(done)); \
		assign fin[K_``nm] = !en || done; \
	end

`define DP(nm, awa, dwa, awb, dwb, old, ro, init, cnt) \
	if (1) begin : nm \
		`EN(`"nm`") wire [awa-1:0] aa; wire [dwa-1:0] da, qad, qar; wire wa; \
		wire [awb-1:0] ab; wire [dwb-1:0] db, qbd, qbr; wire wb, done; \
		dut_``nm dut(.clock(c), .address_a(aa), .data_a(da), .wren_a(wa), .q_a(qad), .enable_a(1'b1), .cs_a(1'b1), \
			.address_b(ab), .data_b(db), .wren_b(wb), .q_b(qbd), .enable_b(1'b1), .cs_b(1'b1)); \
		ref_dp #(.AWA(awa), .DWA(dwa), .AWB(awb), .DWB(dwb), .INIT(init)) rf(.clk0(c), .clk1(c), .aa(aa), .da(da), \
			.wa(wa), .qa(qar), .ab(ab), .db(db), .wb(wb), .qb(qbr)); \
		c_dp #(.NAME(`"nm`"), .AWA(awa), .DWA(dwa), .AWB(awb), .DWB(dwb), .OLD(old), .RO(ro)) cs(.clk(c), \
			.NC(cnt * scale / 100), .aa(aa), .da(da), .wa(wa), .ab(ab), .db(db), .wb(wb), .qa_dut(qad), .qa_ref(qar), \
			.qb_dut(qbd), .qb_ref(qbr), .done(done)); \
		assign fin[K_``nm] = !en || done; \
	end

`define ML(nm, aw, dw, cnt, csp) \
	if (1) begin : nm \
		`EN(`"nm`") wire [aw-1:0] wa, ra; wire [dw-1:0] d, qd, qr; wire we, done; \
		dut_``nm dut(.clock(c), .wraddress(wa), .rdaddress(ra), .data(d), .wren(we), .q(qd) csp); \
		ref_mlab #(.AW(aw), .DW(dw)) rf(.clk(c), .we(we), .d(d), .wa(wa), .ra(ra), .q(qr)); \
		c_mlab #(.NAME(`"nm`"), .AW(aw), .DW(dw)) cs(.clk(c), .NC(cnt * scale / 100), .we(we), .d(d), .wa(wa), \
			.ra(ra), .q_dut(qd), .q_ref(qr), .done(done)); \
		assign fin[K_``nm] = !en || done; \
	end

`define DX(nm, aw, dw, awr, cnt) \
	if (1) begin : nm \
		`EN(`"nm`") wire [aw-1:0] aa, ab; wire [dw-1:0] da, db, qad, qar, qbd, qbr; wire wa, wb, done; \
		dut_``nm dut(.clock0(~c), .clock1(c), .clock2x(c2), .address_a(aa), .data_a(da), .wren_a(wa), .q_a(qad), \
			.enable_a(1'b1), .cs_a(1'b1), .address_b(ab), .data_b(db), .wren_b(wb), .q_b(qbd), .enable_b(1'b1), \
			.cs_b(1'b1)); \
		ref_dp #(.AWA(aw), .DWA(dw), .AWB(aw), .DWB(dw)) rf(.clk0(~c), .clk1(c), .aa(aa), .da(da), .wa(wa), .qa(qar), \
			.ab(ab), .db(db), .wb(wb), .qb(qbr)); \
		c_x #(.NAME(`"nm`"), .AW(aw), .DW(dw), .AWR(awr)) cs(.clk(c), .NC(cnt * scale / 100), .aa(aa), .da(da), \
			.wa(wa), .ab(ab), .db(db), .wb(wb), .qa_dut(qad), .qa_ref(qar), .qb_dut(qbd), .qb_ref(qbr), .done(done)); \
		assign fin[K_``nm] = !en || done; \
	end

`define CSP , .cs(1'b1)
localparam K_hoam = 0, K_iram = 1, K_cx4rom = 2, K_dspprog = 3, K_dspdata = 4, K_vram = 5, K_cgram = 6, K_sprbuf = 7,
	K_regram = 8, K_brr = 9, K_dspnram = 10, K_uart = 11, K_aram = 12, K_bsram = 13, K_oam = 14, K_chdata = 15,
	K_rangetbl = 16, K_cx4cache = 17, K_gsucache = 18, K_cx4ram = 19, NK = 20;
wire [NK-1:0] fin;
integer scale = 100;
initial void'($value$plusargs("scale=%d", scale));
always @(posedge clk) if ($time > 20 && &fin) $finish;

// F1 and F1i
`SP(hoam,     5,  8,  32,   "UNUSED", 260000)
`SP(iram,     11, 8,  2048, "UNUSED", 260000)
`SP(cx4rom,   10, 24, 1024, "rtl/chip/CX4/drom.mif", 170000)
`SP(dspprog,  13, 24, 8096, "rtl/chip/DSP/dsp11b23410_p.mif", 170000)
`SP(dspdata,  13, 16, 7168, "rtl/chip/DSP/dsp11b23410_d.mif", 170000)
// F2
`DP(vram,     15, 8,  15, 8,  0, 0, "UNUSED", 60000)
`DP(cgram,    8,  15, 8,  15, 0, 0, "UNUSED", 60000)
`DP(sprbuf,   8,  9,  8,  9,  0, 0, "UNUSED", 60000)
`DP(regram,   7,  8,  7,  8,  1, 0, "UNUSED", 60000)
`DP(brr,      7,  16, 7,  16, 1, 0, "UNUSED", 60000)
`DP(dspnram,  11, 8,  11, 8,  1, 0, "UNUSED", 60000)
`DP(uart,     9,  8,  9,  8,  0, 0, "UNUSED", 60000)
// F3, F4, F5
`DP(aram,     16, 8,  15, 16, 0, 0, "UNUSED", 150000)
`DP(bsram,    18, 8,  17, 16, 1, 0, "UNUSED", 150000)
`DP(oam,      8,  16, 7,  32, 1, 0, "UNUSED", 260000)
`DP(chdata,   10, 8,  10, 8,  0, 1, "rtl/chip/BSX/bsx121-124.mif", 260000)
// F8
`ML(rangetbl, 5,  7,  130000, `CSP)
`ML(cx4cache, 9,  8,  130000, )
// F6, F7
`DX(gsucache, 9,  8,  0, 260000)
`DX(cx4ram,   12, 8,  1, 260000)

endmodule
