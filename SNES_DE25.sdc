# SPDX-License-Identifier: GPL-3.0-or-later
# The SNES core's own constraints on the DE25-Nano (de25/SPEC.md 5.4, de25/SDRAM-AUDIT.md): read after the shell's.
# de25_pll_core (de25/core_mhz): outclk0 clk_mem (SDRAM controller, DDRAM_CLK), outclk1 CLK_VIDEO (also CX4's 2x RAM
# clock), outclk2 clk_sys, outclk3 clk_mem at the SDRAM_CLK phase (the pin only). One VCO: all four are related.
#
# Unlike SNES.sdc there is no set_max_delay on the SDRAM request or ch0 return: both are one clk_mem (SPEC 2.4,
# split S-A), since the SA-1, CPU Turbo and SuperFX Turbo latch ROM_Q at M8 (SDRAM-AUDIT section 1). A multicycle
# on the request path waits for T14b's launch list; none may reach rbuf, data_read0_new, dout_buf[0] or word[0].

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

# CX4 DATA_RAM (form F7, de25/rtl/snes_ram_a5.sv snes_a5_x2) on CLK_VIDEO: sb, fb and qb_raw load only on the
# CLK_VIDEO edges that are clk_sys rising edges, so a clk_sys launch has two CLK_VIDEO periods to reach them.
# t (its rise detector) must settle by the very next edge: it keeps one. The RAM blocks' own inputs stay at one.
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
