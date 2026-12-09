// SPDX-License-Identifier: GPL-3.0-or-later
// snes_div_a5 against the DE10's own LPM_DIVIDE netlists (Quartus 17 db/, translated by ahdl2v.py), division by zero
// included, every clock; Verilator (the bit-level netlist is too slow event-driven). tb/de25/snes_mf.sh runs it.
`timescale 1ns/1ps

module snes_mf_net_tb;

reg         clk = 0;
reg  [31:0] dn = 0;
reg  [15:0] dd = 1;
wire [31:0] uq, sq, nuq, nsq;
wire [15:0] ur, sr, nur, nsr;
snes_div_a5 #(.IS_SIGNED(0)) dut_u (.clock(clk), .numer(dn), .denom(dd), .quotient(uq), .remain(ur));
snes_div_a5 #(.IS_SIGNED(1)) dut_s (.clock(clk), .numer(dn), .denom(dd), .quotient(sq), .remain(sr));
lpm_divide_jpr net_u (.clock(clk), .numer(dn), .denom(dd), .quotient(nuq), .remain(nur));
lpm_divide_dbr net_s (.clock(clk), .numer(dn), .denom(dd), .quotient(nsq), .remain(nsr));

integer n = 1000000, i, errors = 0, compares = 0, dzero = 0, burst = 0, c;

initial begin
	if ($value$plusargs("n=%d", n)) ;
	for (i = 0; i < n; i = i + 1) begin
		#4 clk = 1;
		#1;
		if (i >= 8) begin
			compares = compares + 2;
			if ({uq, ur} != {nuq, nur}) begin
				errors = errors + 1;
				if (errors < 20) $display("MISMATCH unsigned at %0d: %h vs netlist %h", i, {uq, ur}, {nuq, nur});
			end
			if ({sq, sr} != {nsq, nsr}) begin
				errors = errors + 1;
				if (errors < 20) $display("MISMATCH signed at %0d: %h vs netlist %h", i, {sq, sr}, {nsq, nsr});
			end
		end
		if (burst > 0) burst = burst - 1;
		else begin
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
			else if (c < 5) dd = 16'($urandom % 256 + 1);
			else dd = 16'($urandom);
			if (dd == 0) dzero = dzero + 1;
			if ($urandom % 64 == 0) burst = $urandom % 48;
		end
		#3 clk = 0;
	end
	$display("div netlist: %0d cycles, %0d operand pairs with denominator 0", n, dzero);
	if (errors == 0) $display("PASS divnet compares %0d", compares);
	else $display("FAIL divnet errors %0d compares %0d", errors, compares);
	$finish;
end

endmodule
