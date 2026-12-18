# SPDX-License-Identifier: GPL-3.0-or-later
# The SNES core's constraints on the DE25-Nano (de25/SPEC.md 5.4; clocks 3.2): the SDRAM request and ch0 return get
# no exception (split S-A, M8 consumers in de25/SDRAM-AUDIT.md) but rbuf's below; data_read0_new, dout_buf[0] stay 1 T.

proc snes_clk {n what} {
	set c [get_clocks -nowarn "*|emu|pll|pll_core|de25_pll_core_outclk$n"]
	if {[get_collection_size $c] == 0} {
		post_message -type critical_warning "SNES_DE25.sdc: no clock *|emu|pll|pll_core|de25_pll_core_outclk$n ($what)"
	}
	return $c
}
proc snes_regs {pat what} {
	set r [get_registers -nowarn $pat]
	if {[get_collection_size $r] == 0} {
		post_message -type critical_warning "SNES_DE25.sdc: no register $pat ($what): its constraint is not applied"
	}
	return $r
}

set snes_mem [snes_clk 0 clk_mem]
set snes_vid [snes_clk 1 CLK_VIDEO]
set snes_sys [snes_clk 2 clk_sys]
set snes_ph  [snes_clk 3 SDRAM_CLK]

# ch1 return: dout_buf[1] loads at M8 and WRAM_Q's first user latches at M16 (SDRAM-AUDIT section 1); two clk_mem.
# word[1] selects only dout1's byte (rtl/sdram.sv dout1); dout0 reads neither.
set snes_ch1 [snes_regs {*|emu|sdram|dout_buf[1][*] *|emu|sdram|word[1]} "ch1 return"]
if {[get_collection_size $snes_ch1] > 0 && [get_collection_size $snes_sys] > 0} {
	set_multicycle_path -from $snes_ch1 -to $snes_sys -start -setup 2
	set_multicycle_path -from $snes_ch1 -to $snes_sys -start -hold 1
}

# rbuf (the DQ input register) reaches clk_sys only through the M6-M7 bypass, so an M8 sampler sees dout_buf[0]
# (de25/ROUTEA-NOTES.md, fit 2); two clk_mem, inside the DE10's set_max_delay 23 (SNES.sdc) on the same path.
set snes_rbuf [snes_regs {*|emu|sdram|rbuf[*]} "ch0 bypass source"]
if {[get_collection_size $snes_rbuf] > 0 && [get_collection_size $snes_sys] > 0} {
	set_multicycle_path -from $snes_rbuf -to $snes_sys -start -setup 2
	set_multicycle_path -from $snes_rbuf -to $snes_sys -start -hold 1
}

# CX4 DATA_RAM (F7, snes_a5_x2): sb, fb, qb_raw load only on CLK_VIDEO edges that are clk_sys rises (two periods);
# its rise detector t keeps one, as do the RAM blocks' own inputs (de25/WAVE1-NOTES.md T13).
set snes_x2b [snes_regs {*|CX4|DATA_RAM|*|sb *|CX4|DATA_RAM|*|fb[*] *|CX4|DATA_RAM|*|qb_raw[*]} "F7 port B"]
set snes_x2t [snes_regs {*|CX4|DATA_RAM|*|t} "F7 rise detector"]
if {[get_collection_size $snes_x2b] > 0 && [get_collection_size $snes_sys] > 0 && [get_collection_size $snes_x2t] > 0} {
	set_multicycle_path -from $snes_sys -to $snes_x2b -end -setup 2
	set_multicycle_path -from $snes_sys -to $snes_x2b -end -hold 1
	set_multicycle_path -from $snes_x2t -to $snes_x2b -end -setup 1
	set_multicycle_path -from $snes_x2t -to $snes_x2b -end -hold 0
}

# static after a download, as SNES.sdc
set_false_path -from [snes_regs {*|emu|sdram_download_*} "download registers"] -to [get_registers -nowarn {*|emu|main|*}]
set_false_path -from [snes_regs {*|emu|en216p} en216p]

# the PLL's locked output, two flops into clk_mem (SNES.sv: sdram_init_sr): the first flop samples an asynchronous signal
set_false_path -to [snes_regs {*|emu|sdram_init_sr[0]} "SDRAM init synchroniser"]
