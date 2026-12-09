// SPDX-License-Identifier: GPL-3.0-or-later
// Bench of de25/rtl/snes_mf_a5.{sv,vhd} against Intel's models (altera_mf.v, 220model.v); tb/de25/snes_mf.sh runs it.
// +case=mult|div|scfifo|dcfifo, +n=<vectors>; ends "PASS <case> ..." or "FAIL <case> ...". Rules: de25/WAVE1-NOTES.md (T10).
`timescale 1ns/1ps

module snes_mf_tb;

integer n = 1000000;
reg [8*8-1:0] tcase = "div";
integer errors = 0, compares = 0, skipped = 0, i, k;
reg clk = 0;

task automatic err(input [8*64-1:0] what);
	begin
		errors = errors + 1;
		if (errors <= 20) $display("MISMATCH %0s at %0t", what, $time);
	end
endtask

// ---------------------------------------------------------------------------------------------------------------
// lpm_mult: SA1MULT (signed), SPC7110_UMULT, SPC7110_SMULT against the 220model with the DE10 wrappers' generics.
reg  [15:0] ma, mb;
wire [31:0] m_sa1, m_u, m_s, r_s, r_u;
SA1MULT       dut_sa1 (.dataa(ma), .datab(mb), .result(m_sa1));
SPC7110_UMULT dut_um  (.dataa(ma), .datab(mb), .result(m_u));
SPC7110_SMULT dut_sm  (.dataa(ma), .datab(mb), .result(m_s));
lpm_mult #(.lpm_hint("MAXIMIZE_SPEED=5"), .lpm_representation("SIGNED"), .lpm_type("LPM_MULT"), .lpm_widtha(16),
	.lpm_widthb(16), .lpm_widthp(32)) ref_sm (.dataa(ma), .datab(mb), .result(r_s));
lpm_mult #(.lpm_hint("MAXIMIZE_SPEED=5"), .lpm_representation("UNSIGNED"), .lpm_type("LPM_MULT"), .lpm_widtha(16),
	.lpm_widthb(16), .lpm_widthp(32)) ref_um (.dataa(ma), .datab(mb), .result(r_u));

reg [15:0] mcorner [0:11];
initial begin
	mcorner[0] = 16'h0000; mcorner[1] = 16'h0001; mcorner[2] = 16'h0002; mcorner[3] = 16'h7FFF;
	mcorner[4] = 16'h8000; mcorner[5] = 16'h8001; mcorner[6] = 16'hFFFF; mcorner[7] = 16'hFFFE;
	mcorner[8] = 16'h00FF; mcorner[9] = 16'hFF00; mcorner[10] = 16'h7FFE; mcorner[11] = 16'h5555;
end

task automatic mult_check;
	begin
		#1;
		compares = compares + 3;
		if (m_sa1 !== r_s) err("SA1MULT");
		if (m_s !== r_s) err("SPC7110_SMULT");
		if (m_u !== r_u) err("SPC7110_UMULT");
	end
endtask

// ---------------------------------------------------------------------------------------------------------------
// LPM_DIVIDE 32/16, pipeline 8, remainder positive: DUT against the 220model and a golden computed here from the
// operands of exactly 8 clocks earlier (the DE10 netlist check is snes_mf_net_tb.sv, under Verilator).
reg  [31:0] dn;
reg  [15:0] dd;
wire [31:0] uq, sq, ruq, rsq;
wire [15:0] ur, sr, rur, rsr;
SPC7110_UDIV dut_ud (.clock(clk), .numer(dn), .denom(dd), .quotient(uq), .remain(ur));
SPC7110_SDIV dut_sd (.clock(clk), .numer(dn), .denom(dd), .quotient(sq), .remain(sr));
lpm_divide #(.lpm_drepresentation("UNSIGNED"), .lpm_hint("LPM_REMAINDERPOSITIVE=TRUE"), .lpm_nrepresentation("UNSIGNED"),
	.lpm_pipeline(8), .lpm_type("LPM_DIVIDE"), .lpm_widthd(16), .lpm_widthn(32))
	ref_ud (.clock(clk), .numer(dn), .denom(dd), .quotient(ruq), .remain(rur));
lpm_divide #(.lpm_drepresentation("SIGNED"), .lpm_hint("LPM_REMAINDERPOSITIVE=TRUE"), .lpm_nrepresentation("SIGNED"),
	.lpm_pipeline(8), .lpm_type("LPM_DIVIDE"), .lpm_widthd(16), .lpm_widthn(32))
	ref_sd (.clock(clk), .numer(dn), .denom(dd), .quotient(rsq), .remain(rsr));

reg [31:0] hist_n [0:7];
reg [15:0] hist_d [0:7];
integer    cyc = 0, dzero = 0, xskip = 0;

function automatic [47:0] gold(input [31:0] nn, input [15:0] d, input sgn);
	reg [31:0] tn, tq, q;
	reg [15:0] td, tr, r;
	reg sn, sd;
	begin
		sn = sgn & nn[31];
		sd = sgn & d[15];
		if (d == 0) begin
			// the array's answer: every row subtracts 0 (Quartus 17 alt_u_div, sign_div_unsign)
			gold = sn ? {32'h0, nn[15:0]} : {32'hFFFF_FFFF, nn[15:0]};
		end
		else begin
			tn = sn ? -nn : nn;
			td = sd ? -d : d;
			tq = tn / td;
			tr = tn % td;
			q = (sn ^ sd) ? -tq : tq;
			r = sn ? -tr : tr;
			if (sn && tr != 0) begin
				q = q + (sd ? 32'd1 : -32'd1);
				r = r + td;
			end
			gold = {q, r};
		end
	end
endfunction

task automatic div_operands;
	integer c;
	begin
		c = $urandom % 16;
		case ($urandom % 8)
			0: dn = 32'h0000_0000;  1: dn = 32'h8000_0000;  2: dn = 32'h7FFF_FFFF;  3: dn = 32'hFFFF_FFFF;
			4: dn = $urandom % 70000; 5: dn = -($urandom % 70000);
			default: dn = $urandom;
		endcase
		if (c == 0) dd = 16'h0000;
		else if (c == 1) case ($urandom % 8)
			0: dd = 16'h0001; 1: dd = 16'hFFFF; 2: dd = 16'h8000; 3: dd = 16'h7FFF;
			4: dd = 16'h0002; 5: dd = 16'hFFFE; 6: dd = 16'h8001; default: dd = 16'h0003;
		endcase
		else if (c < 5) dd = $urandom % 256 + 1;
		else dd = $urandom;
	end
endtask

task automatic div_check;
	reg [47:0] gu, gs;
	begin
		#1;
		if (cyc >= 8) begin
			gu = gold(hist_n[7], hist_d[7], 1'b0);
			gs = gold(hist_n[7], hist_d[7], 1'b1);
			compares = compares + 2;
			if ({uq, ur} !== gu) err("UDIV vs golden");
			if ({sq, sr} !== gs) err("SDIV vs golden");
			if (hist_d[7] == 0) dzero = dzero + 1;
			if (^{ruq, rur, rsq, rsr} === 1'bx) xskip = xskip + 1;
			else begin
				compares = compares + 2;
				if ({uq, ur} !== {ruq, rur}) err("UDIV vs 220model");
				if ({sq, sr} !== {rsq, rsr}) err("SDIV vs 220model");
			end
		end
	end
endtask

// ---------------------------------------------------------------------------------------------------------------
// scfifo 32x8 show-ahead: SPC7110_FIFO against the model with the DE10 wrapper's generics (Cyclone III) and with the
// family the DE10 build compiled for (Cyclone V): flags every clock, q every clock the FIFO is not empty. NETLIST: also
// the DE10's own a_dpfifo netlist (ahdl2v.py; Intel's lpm_counter and altsyncram inside): everything, q while empty too.
reg        f_wr = 0, f_rd = 0, f_clr = 0;
reg  [7:0] f_d = 0;
wire [7:0] f_q, f_q3, f_q5;
wire       f_e, f_f, f_e3, f_f3, f_e5, f_f5;
integer    q_cmp = 0, q_x = 0, q_empty_cmp = 0, fill_max = 0, hit_full = 0, hit_empty_rd = 0;
SPC7110_FIFO dut_f (.clock(clk), .data(f_d), .rdreq(f_rd), .sclr(f_clr), .wrreq(f_wr), .empty(f_e), .full(f_f), .q(f_q));
scfifo #(.add_ram_output_register("OFF"), .intended_device_family("Cyclone III"), .lpm_numwords(32),
	.lpm_showahead("ON"), .lpm_type("scfifo"), .lpm_width(8), .lpm_widthu(5), .overflow_checking("ON"),
	.underflow_checking("ON"), .use_eab("ON"))
	ref_f3 (.clock(clk), .data(f_d), .rdreq(f_rd), .sclr(f_clr), .wrreq(f_wr), .empty(f_e3), .full(f_f3), .q(f_q3));
scfifo #(.add_ram_output_register("OFF"), .intended_device_family("Cyclone V"), .lpm_numwords(32),
	.lpm_showahead("ON"), .lpm_type("scfifo"), .lpm_width(8), .lpm_widthu(5), .overflow_checking("ON"),
	.underflow_checking("ON"), .use_eab("ON"))
	ref_f5 (.clock(clk), .data(f_d), .rdreq(f_rd), .sclr(f_clr), .wrreq(f_wr), .empty(f_e5), .full(f_f5), .q(f_q5));

`ifdef NETLIST
wire [7:0] f_qn;
wire       f_en, f_fn;
integer    qn_x = 0;
scfifo_ui91 net_f (.clock(clk), .data(f_d), .rdreq(f_rd), .sclr(f_clr), .wrreq(f_wr), .empty(f_en), .full(f_fn), .q(f_qn));
`endif

task automatic sc_check;
	begin
		#1;
`ifdef NETLIST
		compares = compares + 2;
		if (f_e !== f_en) err("scfifo empty vs DE10 netlist");
		if (f_f !== f_fn) err("scfifo full vs DE10 netlist");
		if (^f_qn === 1'bx) qn_x = qn_x + 1;
		else begin
			compares = compares + 1;
			if (f_q !== f_qn) err("scfifo q vs DE10 netlist");
		end
`endif
		compares = compares + 4;
		if (f_e !== f_e3) err("scfifo empty vs model (Cyclone III)");
		if (f_f !== f_f3) err("scfifo full vs model (Cyclone III)");
		if (f_e !== f_e5) err("scfifo empty vs model (Cyclone V)");
		if (f_f !== f_f5) err("scfifo full vs model (Cyclone V)");
		if (f_f) hit_full = hit_full + 1;
		if (^f_q3 === 1'bx || ^f_q5 === 1'bx) q_x = q_x + 1;
		else if (f_e) q_empty_cmp = q_empty_cmp + 1;
		else begin
			compares = compares + 2;
			q_cmp = q_cmp + 1;
			if (f_q !== f_q3) err("scfifo q vs model (Cyclone III)");
			if (f_q !== f_q5) err("scfifo q vs model (Cyclone V)");
		end
	end
endtask

// ---------------------------------------------------------------------------------------------------------------
// dcfifo 1024x32 show-ahead, both clocks one: msu_fifo and the model (msu_fifo.v's generics), each driven as
// msu_audio.v drives it (write only when not full, read only when not empty), each checked against a scoreboard.
reg         m_clr = 0;
reg         m_wen = 0, m_ren = 0, m_stress = 0;
wire [31:0] m_q, mr_q;
wire        m_full, m_empty, mr_full, mr_empty;
wire  [9:0] m_used, mr_used;
wire        m_wr = m_wen & ~m_full, mr_wr = m_wen & ~mr_full;
wire        m_rd = m_ren & ~m_empty, mr_rd = m_ren & ~mr_empty;
integer     m_wseq = 0, m_rseq = 0, mr_wseq = 0, mr_rseq = 0, m_occ_max = 0, mr_occ_max = 0, m_reads = 0;
msu_fifo #(32, 10) dut_m (.aclr(m_clr), .wrclk(clk), .wrreq(m_wr), .data(word(m_wseq)), .wrfull(m_full),
	.wrusedw(m_used), .rdclk(clk), .rdreq(m_rd), .q(m_q), .rdempty(m_empty), .rdusedw());
dcfifo #(.intended_device_family("Cyclone V"), .lpm_numwords(1024), .lpm_showahead("ON"), .lpm_type("dcfifo"),
	.lpm_width(32), .lpm_widthu(10), .overflow_checking("ON"), .rdsync_delaypipe(4), .read_aclr_synch("OFF"),
	.underflow_checking("ON"), .use_eab("ON"), .write_aclr_synch("OFF"), .wrsync_delaypipe(4))
	ref_m (.aclr(m_clr), .data(word(mr_wseq)), .rdclk(clk), .rdreq(mr_rd), .wrclk(clk), .wrreq(mr_wr), .q(mr_q),
	.rdempty(mr_empty), .wrfull(mr_full), .wrusedw(mr_used), .eccstatus(), .rdfull(), .rdusedw(), .wrempty());

function automatic [31:0] word(input integer s);
	word = s * 32'h9E37_79B1 + 32'h0000_1234;
endfunction

task automatic dc_check;
	begin
		// sampled just before the edge: a read takes the shown word
		if (m_rd) begin
			compares = compares + 1;
			if (m_q !== word(m_rseq)) err("msu_fifo order");
			m_reads = m_reads + 1;
		end
		if (mr_rd) begin
			compares = compares + 1;
			if (mr_q !== word(mr_rseq)) err("dcfifo model order (bench check)");
		end
		if (m_wseq - m_rseq > m_occ_max) m_occ_max = m_wseq - m_rseq;
		if (mr_wseq - mr_rseq > mr_occ_max) mr_occ_max = mr_wseq - mr_rseq;
	end
endtask

always @(posedge clk) begin
	if (tcase == "dcfifo") begin
		if (m_clr) begin
			m_rseq <= m_wseq; mr_rseq <= mr_wseq;
		end
		else begin
			if (m_wr) m_wseq <= m_wseq + 1;
			if (m_rd) m_rseq <= m_rseq + 1;
			if (mr_wr) mr_wseq <= mr_wseq + 1;
			if (mr_rd) mr_rseq <= mr_rseq + 1;
		end
	end
end

// ---------------------------------------------------------------------------------------------------------------
integer burst = 0, phase = 0, pw = 50, pr = 50;

initial begin
	if ($value$plusargs("n=%d", n)) ;
	if ($value$plusargs("case=%s", tcase)) ;
	if (tcase == "mult") begin
		for (i = 0; i < 12; i = i + 1) for (k = 0; k < 12; k = k + 1) begin
			ma = mcorner[i]; mb = mcorner[k]; mult_check;
		end
		for (i = 0; i < n; i = i + 1) begin
			ma = $urandom; mb = $urandom;
			if (i % 7 == 0) ma = mcorner[$urandom % 12];
			if (i % 11 == 0) mb = mcorner[$urandom % 12];
			mult_check;
		end
	end
	else if (tcase == "div") begin
		dn = 0; dd = 1;
		for (i = 0; i < n; i = i + 1) begin
			#4 clk = 1;
			for (k = 7; k > 0; k = k - 1) begin hist_n[k] = hist_n[k-1]; hist_d[k] = hist_d[k-1]; end
			hist_n[0] = dn; hist_d[0] = dd;
			cyc = cyc + 1;
			div_check;
			if (burst > 0) burst = burst - 1;
			else begin
				div_operands;
				if ($urandom % 64 == 0) burst = $urandom % 48;   // operands held, as SPC7110 holds them
			end
			#4 clk = 0;
		end
		$display("div: %0d cycles, %0d divisions by zero, %0d 220model outputs X (division by zero) skipped", cyc, dzero, xskip);
	end
	else if (tcase == "scfifo") begin
		for (i = 0; i < n; i = i + 1) begin
			if (i % 2000 == 0) begin
				phase = $urandom % 4;
				case (phase)
					0: begin pw = 80; pr = 20; end
					1: begin pw = 20; pr = 80; end
					2: begin pw = 50; pr = 50; end
					default: begin pw = 95; pr = 60; end
				endcase
			end
			f_wr = ($urandom % 100) < pw;
			f_rd = ($urandom % 100) < pr;
			f_clr = ($urandom % 700) == 0;
			f_d = $urandom;
			if (f_rd && f_e) hit_empty_rd = hit_empty_rd + 1;
			#4 clk = 1;
			sc_check;
			#4 clk = 0;
		end
		$display("scfifo: q against the models on %0d cycles (not empty), not on %0d (empty: the model holds its last q) or %0d (X)",
			q_cmp, q_empty_cmp, q_x);
		$display("scfifo: full on %0d cycles, %0d reads while empty", hit_full, hit_empty_rd);
`ifdef NETLIST
		$display("scfifo: DE10 netlist q compared on all but %0d cycles (X: its RAM's mixed-port read is DONT_CARE)", qn_x);
`endif
	end
	else if (tcase == "dcfifo") begin
		for (i = 0; m_reads < n; i = i + 1) begin
			if (i % 5000 == 0) m_stress = ($urandom % 3) == 0;
			if (burst > 0) begin burst = burst - 1; m_clr = burst != 0; end
			else if (($urandom % 20000) == 0) begin burst = 3 + $urandom % 40; m_clr = 1; end
			// msu_audio: a 256-dword sector only while used < 768; stress: write whenever not full
			m_wen = m_stress ? ($urandom % 4 != 0) : ((m_used < 768 || (m_wseq % 256) != 0) && ($urandom % 3 != 0));
			m_ren = m_stress ? ($urandom % 8 == 0) : ($urandom % 3 == 0);
			#3 dc_check;
			#1 clk = 1;
			#4 clk = 0;
		end
		compares = compares + 2;
		if (m_occ_max != mr_occ_max) begin
			$display("note: occupancy max msu_fifo %0d, model %0d", m_occ_max, mr_occ_max);
			if (m_occ_max != 1024 || mr_occ_max != 1024) err("dcfifo capacity");
		end
		$display("dcfifo: %0d cycles, msu_fifo %0d words read in order; capacity reached msu_fifo %0d, model %0d", i, m_reads,
			m_occ_max, mr_occ_max);
	end
	if (errors == 0) $display("PASS %0s compares %0d", tcase, compares);
	else $display("FAIL %0s errors %0d compares %0d", tcase, errors, compares);
	$finish;
end

endmodule

`ifdef NETLIST
// The sub-blocks a_dpfifo_ha91 instantiates, as Intel's models with the generics of their DE10 tdf headers.
module cntr_f2b(input clock, cnt_en, sclr, output [3:0] q);
	lpm_counter #(.lpm_width(4), .lpm_direction("UP")) c(.clock(clock), .cnt_en(cnt_en), .sclr(sclr), .q(q));
endmodule
module cntr_g2b(input clock, cnt_en, sclr, output [4:0] q);
	lpm_counter #(.lpm_width(5), .lpm_direction("UP")) c(.clock(clock), .cnt_en(cnt_en), .sclr(sclr), .q(q));
endmodule
module cntr_s27(input clock, cnt_en, sclr, updown, output [4:0] q);
	lpm_counter #(.lpm_width(5)) c(.clock(clock), .cnt_en(cnt_en), .sclr(sclr), .updown(updown), .q(q));
endmodule
module altsyncram_4th1(input [4:0] address_a, address_b, input clock0, input [7:0] data_a, input wren_a, output [7:0] q_b);
	altsyncram #(.operation_mode("DUAL_PORT"), .width_a(8), .widthad_a(5), .numwords_a(32), .width_b(8), .widthad_b(5),
		.numwords_b(32), .address_reg_b("CLOCK0"), .outdata_reg_b("UNREGISTERED"), .rdcontrol_reg_b("CLOCK0"),
		.read_during_write_mode_mixed_ports("DONT_CARE"), .power_up_uninitialized("FALSE"),
		.intended_device_family("Cyclone V"), .lpm_type("altsyncram"))
	r(.clock0(clock0), .address_a(address_a), .data_a(data_a), .wren_a(wren_a), .address_b(address_b), .q_b(q_b));
endmodule
`endif
