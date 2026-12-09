// SPDX-License-Identifier: GPL-3.0-or-later
// snes_mf_a5.sv -- msu_fifo, the SPC7110 FIFO core and the SPC7110 divider core without Cyclone V megafunctions.
// Contract and evidence: de25/WAVE1-NOTES.md (T10); benches: tb/de25/snes_mf.sh.

`default_nettype none

module snes_div_a5 #(parameter IS_SIGNED = 0) (
	input  wire        clock,
	input  wire [31:0] numer,
	input  wire [15:0] denom,
	output wire [31:0] quotient,
	output wire [15:0] remain
);

// Four array rows per pipeline rank; a row subtracts when the 17-bit partial remainder does not borrow.
function automatic [19:0] rows4(input [15:0] r, input [3:0] nb, input [15:0] d);
	reg [17:0] t;
	reg [15:0] rr;
	reg  [3:0] qb;
	integer    k;
	begin
		rr = r;
		for (k = 3; k >= 0; k = k - 1) begin
			t = {1'b0, rr, nb[k]} - {2'b00, d};
			qb[k] = ~t[17];
			rr = t[17] ? {rr[14:0], nb[k]} : t[15:0];
		end
		rows4 = {rr, qb};
	end
endfunction

// Operands as sign_div_unsign: a negative numerator is complemented (not negated), a negative denominator negated.
wire        n_neg = IS_SIGNED && numer[31];
wire        d_neg = IS_SIGNED && denom[15];
wire [31:0] n_in  = n_neg ? ~numer : numer;
wire [15:0] d_in  = d_neg ? 16'd0 - denom : denom;

reg  [31:0] n_s [1:8];
reg  [15:0] d_s [1:8];
reg  [15:0] r_s [1:8];
reg  [31:0] q_s [1:8];
reg   [8:1] nn_s, dn_s;
reg  [19:0] st [0:7];
integer     i, j;

always @* begin
	st[0] = rows4(16'd0, n_in[31:28], d_in);
	for (j = 1; j < 8; j = j + 1) st[j] = rows4(r_s[j], n_s[j][31:28], d_s[j]);
end

always @(posedge clock) begin
	n_s[1]  <= {n_in[27:0], 4'd0};
	d_s[1]  <= d_in;
	r_s[1]  <= st[0][19:4];
	q_s[1]  <= {28'd0, st[0][3:0]};
	nn_s[1] <= n_neg;
	dn_s[1] <= d_neg;
	for (i = 1; i < 8; i = i + 1) begin
		n_s[i+1]  <= {n_s[i][27:0], 4'd0};
		d_s[i+1]  <= d_s[i];
		r_s[i+1]  <= st[i][19:4];
		q_s[i+1]  <= {q_s[i][27:0], st[i][3:0]};
		nn_s[i+1] <= nn_s[i];
		dn_s[i+1] <= dn_s[i];
	end
end

// Remainder made positive as the netlist does it: denominator - remainder - 1 for a negative numerator.
wire [31:0] pre_q = nn_s[8] ? ~q_s[8] : q_s[8];
assign quotient = dn_s[8] ? 32'd0 - pre_q : pre_q;
assign remain   = nn_s[8] ? d_s[8] - r_s[8] - 16'd1 : r_s[8];

endmodule

// ---------------------------------------------------------------------------------------------------------------
module snes_fifo_a5 #(parameter WIDTH = 8, WIDTHU = 5) (
	input  wire              clock,
	input  wire              aclr,
	input  wire              sclr,
	input  wire [WIDTH-1:0]  data,
	input  wire              wrreq,
	input  wire              rdreq,
	output wire [WIDTH-1:0]  q,
	output wire              empty,
	output wire              full,
	output wire [WIDTHU-1:0] usedw
);

localparam [WIDTHU-1:0] LAST = {WIDTHU{1'b1}};

reg               empty_dff = 1'b0, full_dff = 1'b0, rd_ptr_lsb = 1'b0;
reg               is_0_n = 1'b0, is_1 = 1'b0, is_2 = 1'b0;
reg  [WIDTHU-1:0] low_addressa = '0, wr_ptr = '0, used = '0;
reg  [WIDTHU-2:0] rd_ptr_msb = '0;

wire              vr = rdreq & empty_dff;
wire              vw = wrreq & ~full_dff;
wire              is_0 = ~is_0_n;
wire              same = ~(vw ^ vr);
wire              will_0 = sclr | (is_1 & vr & ~vw) | (is_0 & same);
wire              will_1 = ~sclr & ((is_1 & same) | (is_0 & vw & ~vr) | (is_2 & vr & ~vw));
wire              will_2 = ~sclr & ((is_2 & same) | (is_1 & vw & ~vr) | ((used == 3) & vr & ~vw));
wire              wait_state = will_1 & vw;
wire [WIDTHU-1:0] rd_ptr = {rd_ptr_msb, ~rd_ptr_lsb};
wire [WIDTHU-1:0] rd_addr = vr ? rd_ptr : low_addressa;

always @(posedge clock or posedge aclr) begin
	if (aclr) begin
		empty_dff    <= 1'b0;
		full_dff     <= 1'b0;
		rd_ptr_lsb   <= 1'b0;
		is_0_n       <= 1'b0;
		is_1         <= 1'b0;
		is_2         <= 1'b0;
		low_addressa <= '0;
		wr_ptr       <= '0;
		used         <= '0;
		rd_ptr_msb   <= '0;
	end
	else begin
		empty_dff    <= ~(will_0 | wait_state) & ~sclr;
		full_dff     <= ~sclr & ((vw & ~vr & (used == LAST)) | (full_dff & same));
		low_addressa <= sclr ? '0 : rd_addr;
		if (vr | sclr) rd_ptr_lsb <= ~rd_ptr_lsb & ~sclr;
		is_0_n       <= ~will_0;
		is_1         <= will_1;
		is_2         <= will_2;
		if (sclr) rd_ptr_msb <= '0; else if (vr & ~rd_ptr_lsb) rd_ptr_msb <= rd_ptr_msb + 1'd1;
		if (sclr) wr_ptr <= '0; else if (vw) wr_ptr <= wr_ptr + 1'd1;
		if (sclr) used <= '0; else if (vw ^ vr) used <= vw ? used + 1'd1 : used - 1'd1;
	end
end

// The netlist's RAM: write port at wr_ptr, read address registered, q unregistered (one clock from rd_addr).
reg [WIDTH-1:0] ram [0:(1<<WIDTHU)-1];
reg [WIDTH-1:0] q_r = '0;
integer         m;
initial for (m = 0; m < (1<<WIDTHU); m = m + 1) ram[m] = '0;
always @(posedge clock) begin
	if (vw) ram[wr_ptr] <= data;
	q_r <= ram[rd_addr];
end

assign q     = q_r;
assign empty = ~empty_dff;
assign full  = full_dff;
assign usedw = used;

endmodule

// ---------------------------------------------------------------------------------------------------------------
module msu_fifo #(parameter WIDTH = 32, DEPTH = 10) (
	input  wire             aclr,

	input  wire             wrclk,
	input  wire             wrreq,
	input  wire [WIDTH-1:0] data,
	output wire             wrfull,
	output wire [DEPTH-1:0] wrusedw,

	input  wire             rdclk,
	input  wire             rdreq,
	output wire [WIDTH-1:0] q,
	output wire             rdempty,
	output wire [DEPTH-1:0] rdusedw
);

snes_fifo_a5 #(.WIDTH(WIDTH), .WIDTHU(DEPTH)) fifo (
	.clock (wrclk),
	.aclr  (aclr),
	.sclr  (1'b0),
	.data  (data),
	.wrreq (wrreq),
	.rdreq (rdreq),
	.q     (q),
	.empty (rdempty),
	.full  (wrfull),
	.usedw (wrusedw)
);

assign rdusedw = wrusedw;

endmodule

`default_nettype wire
