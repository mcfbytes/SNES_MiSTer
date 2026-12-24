// SPDX-License-Identifier: GPL-3.0-or-later
// Savestates and MSU-1 data through the DE25-Nano's DDR port (tb/de25/snes_ddram.sh): savestates.sv, MSU.sv,
// msu_data_store.sv, the ddram under test and the framework's ddr_axi4 on a memory model. The console moves a byte every
// 8 clk_sys and never waits, as its DMA does. A read takes +lat ns; the port stops for +long ns about every +per ns.
`timescale 1ps/1ps
module snes_ddram_tb;
integer LONG = 0, PER = 97000, LAT = 457, ROUNDS = 3, CROSS = 0, SEED = 1;
localparam N = 16381, SLOT = 32'h3F80_0000, MSU = 32'h2060_0000;
localparam [31:0] BASE = SLOT + 32'h10_0000;   // slot 1
initial begin
	void'($value$plusargs("long=%d", LONG)); void'($value$plusargs("per=%d", PER)); void'($value$plusargs("lat=%d", LAT));
	void'($value$plusargs("cross=%d", CROSS)); void'($value$plusargs("seed=%d", SEED));
end
reg m = 0, s = 0, k = 0;
always #5820 m = ~m;
always #5000 k = ~k;
initial begin #5820; forever begin s = 1; #23280 s = 0; #23280; end end

// the console's bus
reg rst = 0, save = 0, load = 0, crd = 1, cwr = 1, f = 0;
reg [23:0] ca = 0; reg [7:0] di = 0;
wire [7:0] sdo, be, mdo; wire [63:0] dout, ddo; wire [21:3] addr; wire we, req, ack, msel;
savestates ss(.reset_n(rst), .clk(s), .save(save), .save_sd(1'b1), .load(load), .slot(2'd1), .ram_size(4'd0), .rom_type(8'd0),
	.sysclkf_ce(f), .sysclkr_ce(1'b0), .romsel_n(1'b1), .rom_q(16'd0), .ca(ca), .cpurd_n(crd), .cpuwr_n(cwr),
	.pa(8'h80), .pard_n(1'b1), .pawr_n(1'b1), .di(di), .ss_do(sdo), .rom_addr(), .ext_addr(), .spc_di(8'd0),
	.ddr_di(dout), .ddr_do(ddo), .ddr_ack(ack), .ddr_addr(addr), .ddr_we(we), .ddr_be(be), .ddr_req(req),
	.aram_sel(), .dsp_regs_sel(), .smp_regs_sel(), .ppu_di(8'd0), .bsram_sel(), .bsram_di(8'd0), .dspn_regs_sel(),
	.dspn_ram_sel(), .dspn_di(8'd0), .gsu_regs_sel(), .gsu_di(8'd0), .cx4_regs_sel(), .cx4_cache_sel(), .cx4_di(8'd0),
	.cx4_ss_ok(1'b1), .sa1_active(1'b0), .sa1_a(24'd0), .sa1_di(8'd0), .sa1_rd_n(1'b1), .sa1_wr_n(1'b1),
	.sa1_sa1_romsel(1'b0), .sa1_sns_romsel(1'b0), .ss_do_ovr(), .ss_rom_ovr(), .ss_busy());

wire [31:0] ra; wire rsd, rs, rn, mreq, mack; wire [31:3] mad; wire [63:0] mq; wire [7:0] rdo;
MSU mr(.CLK(s), .RST_N(rst), .ENABLE(1'b1), .RD_N(crd), .WR_N(cwr), .SYSCLKF_CE(f), .ADDR(ca), .DIN(di), .DOUT(mdo), .MSU_SEL(msel),
	.track_num(), .track_request(), .track_mounting(1'b0), .volume(), .status_track_missing(1'b0), .status_audio_repeat(),
	.status_audio_playing(), .audio_stop(1'b0), .audio_resume(), .audio_sector(22'd0), .resume_sector(), .audio_loop_index(32'd0),
	.resume_loop_index(), .data_addr(ra), .data(rdo), .data_ack(rsd), .data_seek(rs), .data_req(rn));
msu_data_store ms(.clk_sys(s), .base_addr(MSU), .rd_next(rn), .rd_seek(rs), .rd_seek_done(rsd), .rd_addr(ra),
	.ram_addr(mad), .ram_req(mreq), .ram_ack(mack), .ram_din(mq), .rd_dout(rdo));

wire rd, wr, v, dbusy; wire [7:0] bc, dbe; wire [28:0] da; wire [63:0] dd, q;
ddram d(.DDRAM_CLK(m), .DDRAM_BUSY(dbusy), .DDRAM_BURSTCNT(bc), .DDRAM_ADDR(da), .DDRAM_DOUT(q), .DDRAM_DOUT_READY(v),
	.DDRAM_RD(rd), .DDRAM_DIN(dd), .DDRAM_BE(dbe), .DDRAM_WE(wr), .cache_rst(~rst),
	.rdaddr({10'b0011_1111_10, addr[21:3]}), .dout(dout), .rom_din(ddo), .rom_be(be), .rom_we(we), .rom_req(req), .rom_ack(ack),
`ifdef DE10_DDRAM
	.wraddr(31'd0), .din(16'd0), .we_req(1'b0), .we_ack(),
`endif
	.rdaddr2(mad), .dout2(mq), .rd_req2(mreq), .rd_ack2(mack));

// the port, as sys_top_de25 builds it
reg krst = 1, mrst = 1;
wire [39:0] awa, ara; wire [7:0] awl, arl; wire awv, arv, wv, wl; wire [255:0] wd; wire [31:0] ws; wire [15:0] oob; wire rerr;
reg awr = 0, arr = 0, wrd = 0, bv = 0, rv = 0, rl = 0; reg [255:0] rdt = 0; wire rrd;
ddr_axi4 #(.RD_OUT(4), .WR_OUT(4)) port(.clk(k), .rst(krst), .run(1'b1), .idle(), .drained(), .oob(oob), .rerr(rerr), .port_open(),
	.ram1_clk(m), .rst_ram1(mrst), .ram1_reset_req(1'b0), .ram1_address(da), .ram1_burstcount(bc), .ram1_waitrequest(dbusy),
	.ram1_readdata(q), .ram1_readdatavalid(v), .ram1_read(rd), .ram1_writedata(dd), .ram1_byteenable(dbe), .ram1_write(wr),
	.ram2_clk(k), .rst_ram2(krst), .ram2_reset_req(1'b0), .ram2_address(29'd0), .ram2_burstcount(8'd0), .ram2_waitrequest(),
	.ram2_readdata(), .ram2_readdatavalid(), .ram2_read(1'b0), .ram2_writedata(64'd0), .ram2_byteenable(8'd0), .ram2_write(1'b0),
	.vbuf_reset_req(1'b0), .vbuf_address(28'd0), .vbuf_burstcount(8'd0), .vbuf_waitrequest(), .vbuf_readdata(),
	.vbuf_readdatavalid(), .vbuf_read(1'b0), .vbuf_writedata(128'd0), .vbuf_byteenable(16'd0), .vbuf_write(1'b0),
	.m_awid(), .m_awaddr(awa), .m_awlen(awl), .m_awsize(), .m_awburst(), .m_awlock(), .m_awcache(), .m_awprot(), .m_awqos(),
	.m_awuser(), .m_awregion(), .m_awvalid(awv), .m_awready(awr), .m_wdata(wd), .m_wstrb(ws), .m_wlast(wl), .m_wuser(),
	.m_wvalid(wv), .m_wready(wrd), .m_bid(5'd0), .m_bresp(2'd0), .m_bvalid(bv), .m_bready(), .m_arid(), .m_araddr(ara),
	.m_arlen(arl), .m_arsize(), .m_arburst(), .m_arlock(), .m_arcache(), .m_arprot(), .m_arqos(), .m_aruser(), .m_arregion(),
	.m_arvalid(arv), .m_arready(arr), .m_rid(5'd0), .m_rdata(rdt), .m_rresp(2'd0), .m_rlast(rl), .m_rvalid(rv), .m_rready(rrd));

// the memory: one transaction of each direction at a time, everything held while stop is up; a word not written holds a pattern
reg [63:0] mem [int unsigned];
function [63:0] pat(input [28:0] a); pat = {a, 3'd7, a[15:0] * 16'd40503, a[15:0] ^ 16'hA55A}; endfunction
function [63:0] rdm(input [28:0] a); rdm = mem.exists(a) ? mem[a] : pat(a); endfunction
reg stp = 0, sth = 0, stop = 0; always @(negedge k) stop = (stp || sth) && !wrd && !awr && !arr && !rv;   // between transactions
initial begin : stops
	integer sd; sd = SEED;
	#1; if (LONG != 0) forever begin #((PER / 2 + $unsigned($random(sd)) % PER) * 1000.0); stp = 1; #(LONG * 1000.0); stp = 0; end
end
// one stop behind a load's first words
always @(posedge k) if (LONG != 0 && arv && arr && ara == 40'h00_8000_0000 + BASE + 64) begin sth = 1; #(LONG * 1000.0); sth = 0; end
integer rt = 0, wt = 0, i, bl = 0, maxb = 0, nr = 0, nw = 0; reg [39:0] raq, waq; reg [7:0] rnq; reg rb = 0; reg [1:0] wb = 0; reg [28:0] wx; reg [63:0] w;
always @(posedge k) begin
	awr <= 0; arr <= 0; bv <= 0;
	if (rv && rrd) rv <= 0;
	if (!stop) begin
		if (arv && !arr && !rb) begin arr <= 1; raq = ara; rnq = arl; rb = 1; rt = LAT / 10 - 12; nr = nr + 1; end   // 12: the port's own clocks
		else if (rb && rt > 0) rt = rt - 1;
		else if (rb && (!rv || rrd)) begin
			for (i = 0; i < 4; i = i + 1) rdt[i*64 +: 64] <= rdm(((raq[31:0] - 32'h8000_0000) >> 3) + i);
			rv <= 1; rl <= rnq == 0; raq = raq + 32; if (rnq == 0) rb = 0; else rnq = rnq - 1;
		end
		if (awv && !awr && wb == 0) begin awr <= 1; waq = awa; wb = 1; wrd <= 1; nw = nw + 1; end
		else if (wb == 1 && wrd && wv) begin
			for (i = 0; i < 32; i = i + 1) if (ws[i]) begin
				wx = ((waq[31:0] - 32'h8000_0000) >> 3) + i / 8; w = rdm(wx); w[(i % 8)*8 +: 8] = wd[i*8 +: 8]; mem[wx] = w;
			end
			waq = waq + 32; if (wl) begin wrd <= 0; wt = 4; wb = 2; end
		end
		else if (wb == 2) begin if (wt > 0) wt = wt - 1; else begin bv <= 1; wb = 0; end end
	end
	else if (wrd && wv) begin $display("FAIL bench: a write beat in a stop"); $finish; end
end
always @(posedge m) begin
	bl = (dbusy && (rd | wr)) ? bl + 1 : 0; if (bl > maxb) maxb = bl;
	if (rd && wr) begin $display("FAIL read and write together"); $finish; end
end

// one 8-clock bus cycle of the console, the strobe low for its last 6
task cyc(input [23:0] a, input w, input [7:0] wd, output [7:0] o);
	begin
		ca <= a; di <= wd; crd <= 1; cwr <= 1; @(posedge s); @(posedge s); if (w) cwr <= 0; else crd <= 0;
		repeat (5) @(posedge s); f <= 1; @(posedge s); o = msel ? mdo : sdo; f <= 0; crd <= 1; cwr <= 1;
	end
endtask
function [7:0] sb(input integer r, input integer n);
	case (n) 0: sb = "S"; 1: sb = "N"; 2: sb = "E"; 3: sb = "S"; default: sb = (n * 37) ^ (n >> 8) ^ (r * 91); endcase
endfunction
integer r, n, c, j, e_msu = 0, e_sav = 0, e_load = 0; reg [7:0] o; reg [63:0] x; reg [31:0] pa;
task msu(input [31:0] a, input integer len);   // a seek, its busy bit polled, then a DMA from $2001
	begin
		for (n = 0; n < 4; n = n + 1) cyc(24'h002000 + n, 1, a[n*8 +: 8], o);
		c = 0; do begin cyc(24'h002000, 0, 0, o); c = c + 1; end while (o[7] && c < 5000);
		if (o[7]) e_msu = e_msu + len;
		else for (n = 0; n < len; n = n + 1) begin
			cyc(24'h002001, 0, 0, o);
			pa = MSU + a + n; if (pa >= 32'h2200_0000) pa = pa + 32'h0080_0000;
			x = rdm(pa >> 3); if (o !== x[pa[2:0] * 8 +: 8]) e_msu = e_msu + 1;
		end
	end
endtask
initial begin
	repeat (20) @(posedge s); krst <= 0; mrst <= 0; repeat (20) @(posedge s); rst <= 1; repeat (20) @(posedge s);
	for (r = 0; r < ROUNDS; r = r + 1) begin
		for (j = 0; j < 24; j = j + 1) msu(32'h4000 * j + r * 77 + j, 1 + j % 9);   // seeks into a read-ahead still under way
		msu(CROSS != 0 ? 32'h019F_F000 - r * 8 + r : 32'h1000 * r + r, 8192);
		// a save, started just behind an MSU read
		save <= 1; repeat (4) @(posedge s); save <= 0;
		cyc(24'h00FFEA, 0, 0, o); cyc(24'h00FFEB, 0, 0, o); cyc(24'hC06001, 1, 0, o);
		for (n = 0; n < N; n = n + 1) cyc(24'hC06000, 1, sb(r, n), o);
		cyc(24'hC0600E, 1, 0, o);
		repeat (1000) @(posedge s); cyc(24'h008008, 0, 0, o);
		#100_000_000;
		for (n = 0; n < N; n = n + 1) begin x = rdm((BASE + 8 + n) >> 3); if (x[(n & 7) * 8 +: 8] !== sb(r, n)) e_sav = e_sav + 1; end
		x = rdm(BASE >> 3); if (x !== {(32'd8 + N) >> 2, r + 32'd1}) begin e_sav = e_sav + 8; $display("header %h", x); end
		// a load of a good file, whatever the save made
		for (n = 0; n < N; n = n + 1) begin pa = BASE + 8 + n; w = rdm(pa >> 3); w[pa[2:0] * 8 +: 8] = sb(r + 9, n); mem[pa >> 3] = w; end
		load <= 1; repeat (4) @(posedge s); load <= 0;
		c = 0; while (!ss.load_ready && c < 20000) begin @(posedge s); c = c + 1; end
		if (!ss.load_ready) e_load = e_load + N;
		else begin
			cyc(24'h00FFEA, 0, 0, o); cyc(24'h00FFEB, 0, 0, o); cyc(24'hC06001, 1, 0, o);
			c = 0; do begin cyc(24'hC0600F, 0, 0, o); c = c + 1; end while (o[1] && c < 5000);
			for (n = 0; n < N; n = n + 1) begin cyc(24'hC06000, 0, 0, o); if (o !== sb(r + 9, n)) e_load = e_load + 1; end
			cyc(24'h008008, 0, 0, o); repeat (100) @(posedge s);
		end
	end
	$display("stops of %0d ns: %0d rounds, %0d reads, %0d writes, longest BUSY on a command %0d ns; wrong bytes: save %0d of %0d, load %0d of %0d, MSU %0d of %0d",
		LONG, ROUNDS, nr, nw, maxb * 1164 / 100, e_sav, ROUNDS * N, e_load, ROUNDS * N, e_msu, ROUNDS * (8192 + 111));
	if (oob != 0 || rerr) $display("FAIL oob %0d rerr %0d", oob, rerr);
	else if (e_sav + e_load + e_msu == 0) $display("PASS"); else $display("FAIL");
	$finish;
end
initial begin #(64'd900_000_000_000); $display("FAIL timeout"); $finish; end
`ifdef DE10_DDRAM
initial begin d.rom_ack = 0; d.rd_ack2 = 0; d.we_ack = 0; d.cache_valid = 0; end
`endif
initial begin ss.ddr_req = 0; ms.ram_req = 0; ms.rd_seek_done = 0; end
endmodule
