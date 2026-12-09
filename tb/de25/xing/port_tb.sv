// T14a bench only: rtl/sdram.sv (DE10 text) on gen_stim.py's stimulus; prints the control path per clk_mem.
`timescale 1ps/1ps
module port_tb;
	reg clk = 0;
	always #5820 clk = ~clk;
	reg [23:0] addr0 = 0, addr1 = 0; reg [15:0] din0 = 0, din1 = 0;
	reg rd0 = 0, wr0 = 0, word0 = 0, rd1 = 0, wr1 = 0, rfs1 = 0, word1 = 0;
	wire [15:0] dq, d0, d1, sd; wire [12:0] A; wire [1:0] BA; wire ncs, nwe, nras, ncas, clko, cke, dqml, dqmh, sr;
	sdram s(.SDRAM_DQ(dq), .SDRAM_A(A), .SDRAM_DQML(dqml), .SDRAM_DQMH(dqmh), .SDRAM_BA(BA), .SDRAM_nCS(ncs),
		.SDRAM_nWE(nwe), .SDRAM_nRAS(nras), .SDRAM_nCAS(ncas), .SDRAM_CLK(clko), .SDRAM_CKE(cke),
		.init(1'b0), .clk(clk), .addr0(addr0), .din0(din0), .dout0(d0), .wr0(wr0), .rd0(rd0), .word0(word0),
		.addr1(addr1), .din1(din1), .dout1(d1), .wr1(wr1), .rd1(rd1), .rfs1(rfs1), .word1(word1),
		.sni_addr(25'd0), .sni_din(16'd0), .sni_dout(sd), .sni_wr_req(1'b0), .sni_rd_req(1'b0), .sni_word(1'b0), .sni_ready(sr));
	integer f, r, ph = 0, n = 0;
	reg [23:0] a0, a1; reg [15:0] x0, x1; integer i0, i1, i2, i3, i4, i5, i6;
	initial f = $fopen("stim.txt", "r");
	always @(posedge clk) begin
		if (s.init_done)
			$display("%b %h %h %b %h %b %b %b %b %b %b", {nras, ncas, nwe}, A, BA, s.SDRAM_DQ !== 16'hzzzz,
				(s.SDRAM_DQ !== 16'hzzzz) ? s.SDRAM_DQ : 16'h0, s.data_read, s.data_read0_new, s.out_read, s.out_bank,
				s.word[0], s.word[1]);
		if (ph == 0) begin
			r = $fscanf(f, "%h %h %d %d %d %h %h %d %d %d %d\n", a0, x0, i0, i1, i2, a1, x1, i3, i4, i5, i6);
			if (r != 11) $finish;
			addr0 <= a0; din0 <= x0; rd0 <= i0; wr0 <= i1; word0 <= i2;
			addr1 <= a1; din1 <= x1; rd1 <= i3; wr1 <= i4; rfs1 <= i5; word1 <= i6;
		end
		ph <= (ph + 1) % 4;
	end
endmodule
module altddio_out #(parameter extend_oe_disable="", intended_device_family="", invert_output="", lpm_hint="",
	lpm_type="", oe_reg="", power_up_high="", width=1)
	(input [width-1:0] datain_h, datain_l, input outclock, output [width-1:0] dataout, input aclr, aset, oe, outclocken, sclr, sset);
	assign dataout = outclock ? datain_h : datain_l;
endmodule
