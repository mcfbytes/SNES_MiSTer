-- SNES bench only: the CX4's DMA from ROM to its data RAM on sdram_vis, at every WS1 and several start phases,
-- and the $7000-$7BFF and $7FC0-$7FEF mirrors. A byte is wrong when the RAM differs from the ROM image.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;
use work.xing_pkg.all;
use work.xing_mem.all;

entity cx4_tb is
	generic (EXTRA0 : natural := 0; ROM_FILE : string := "rom.hex");
end entity;

architecture tb of cx4_tb is
	constant LEN : natural := 192;
	signal clk_mem, clk_sys, rst_n, ce_f, ce_r : std_logic := '0';
	signal done : boolean := false;
	signal ca : std_logic_vector(23 downto 0) := x"00FFFF";
	signal di, do, bq, ssd, ssc : std_logic_vector(7 downto 0) := x"00";
	signal rd_n, wr_n : std_logic := '1';
	signal rom_a : std_logic_vector(22 downto 0);
	signal rom_q, dq_o, dq_i, d1 : std_logic_vector(15 downto 0);
	signal ce_n, oe_n, wordf, irq_n, ma, idle, init_done, dq_e, rd0 : std_logic;
	signal bs_a : std_logic_vector(19 downto 0);
	signal bs_d : std_logic_vector(7 downto 0);
	signal bs_c, bs_o, bs_w : std_logic;
	signal addr0 : std_logic_vector(23 downto 0);
	signal cmd : std_logic_vector(2 downto 0);
	signal pa : std_logic_vector(12 downto 0);
	signal ba : std_logic_vector(1 downto 0);
	signal dbg : std_logic_vector(6 downto 0);
	signal n1, n2, n3, n4 : natural;
begin
	process
		variable k : natural := 0;
	begin
		while not done loop
			clk_mem <= '1';
			if k mod 4 = 0 then clk_sys <= '1'; elsif k mod 4 = 2 then clk_sys <= '0'; end if;
			wait for TMEM / 2; clk_mem <= '0'; wait for TMEM / 2; k := k + 1;
		end loop;
		wait;
	end process;

	u_map : entity work.CX4Map port map(
		MCLK => clk_sys, RST_N => rst_n, ENABLE => '1', CA => ca, DI => di, DO => do, CPURD_N => rd_n, CPUWR_N => wr_n,
		PA => x"FF", PARD_N => '1', PAWR_N => '1', ROMSEL_N => '1', RAMSEL_N => '1', SYSCLKF_CE => ce_f,
		SYSCLKR_CE => ce_r, REFRESH => '0', IRQ_N => irq_n, ROM_ADDR => rom_a, ROM_Q => rom_q, ROM_CE_N => ce_n,
		ROM_OE_N => oe_n, ROM_WORD => wordf, BSRAM_ADDR => bs_a, BSRAM_D => bs_d, BSRAM_Q => bq, BSRAM_CE_N => bs_c,
		BSRAM_OE_N => bs_o, BSRAM_WE_N => bs_w, MAP_ACTIVE => ma, MAP_CTRL => x"40", ROM_MASK => x"0FFFFF",
		BSRAM_MASK => x"000000", SS_BUSY => '0', SS_WR => '0', SS_DO => ssd, SS_CACHE_A => (others => '0'),
		SS_CACHE_SEL => '0', SS_CACHE_DI => x"00", SS_CACHE_DO => ssc, SS_IDLE => idle);
	addr0 <= '0' & rom_a;
	rd0 <= '0' when rst_n = '0' else not oe_n;
	u_ctl : entity work.sdram_vis generic map(EXTRA0 => EXTRA0) port map(
		clk => clk_mem, addr0 => addr0, din0 => x"0000", dout0 => rom_q, wr0 => '0', rd0 => rd0, word0 => wordf,
		addr1 => (others => '0'), din1 => x"0000", dout1 => d1, wr1 => '0', rd1 => '0', rfs1 => '0', word1 => '0',
		p_cmd => cmd, p_a => pa, p_ba => ba, p_dq_o => dq_o, p_dq_e => dq_e, init_done_o => init_done, dbg => dbg,
		dq_in => dq_i);
	u_chip : entity work.sdr_chip port map(clk_mem, cmd, pa, ba, dq_o, dq_e, dq_i, n1, n2, n3, n4);

	process
		variable l : line;
		variable bad, clks, w, mir : natural;
		variable t0 : time;
		variable v : std_logic_vector(7 downto 0);
		-- a CPU cycle of 6 clk_sys: address at R, data latched or stored at F
		procedure cyc(a : std_logic_vector(23 downto 0); wr : boolean; d : std_logic_vector(7 downto 0)) is
		begin
			ca <= a; di <= d;
			if wr then wr_n <= '0'; else rd_n <= '0'; end if;
			ce_r <= '1'; wait until rising_edge(clk_sys); ce_r <= '0';
			for i in 1 to 4 loop wait until rising_edge(clk_sys); end loop;
			ce_f <= '1'; wait until rising_edge(clk_sys); v := do;
			ce_f <= '0'; wr_n <= '1'; rd_n <= '1';
		end procedure;
		procedure poke(a : std_logic_vector(15 downto 0); d : natural) is
		begin cyc(x"00" & a, true, std_logic_vector(to_unsigned(d, 8))); end procedure;
		procedure peek(a : natural) is
		begin cyc(x"00" & std_logic_vector(to_unsigned(a, 16)), false, x"00"); end procedure;
	begin
		MEM.load(ROM_FILE);
		wait until init_done = '1'; wait until rising_edge(clk_sys); rst_n <= '1';
		for i in 1 to 20 loop wait until rising_edge(clk_sys); end loop;
		for ws in 0 to 7 loop
			bad := 0; clks := 0;
			for ph in 0 to 29 loop
				for i in 1 to 1 + ph loop wait until rising_edge(clk_sys); end loop;
				for i in 0 to LEN - 1 loop poke(std_logic_vector(to_unsigned(16#6000# + i, 16)), 16#5A#); end loop;
				poke(x"7F50", ws * 16 + 3);
				poke(x"7F40", ph * 7); poke(x"7F41", 16#81#); poke(x"7F42", 0);
				poke(x"7F43", LEN); poke(x"7F44", 0); poke(x"7F45", 0); poke(x"7F46", 16#60#);
				poke(x"7F47", 0); t0 := now;
				wait until rising_edge(clk_sys); wait until falling_edge(clk_sys);   -- DMA_RUN is up now
				while idle = '0' loop wait until rising_edge(clk_sys); end loop;
				clks := clks + (now - t0) / TSYS;
				for i in 0 to LEN - 1 loop
					peek(16#6000# + i);
					w := MEM.get(0, (16#100# + ph * 7 + i) / 2);
					if (ph * 7 + i) mod 2 = 1 then w := w / 256; end if;
					if v /= std_logic_vector(to_unsigned(w mod 256, 8)) then bad := bad + 1; end if;
				end loop;
			end loop;
			write(l, "cx4 dma WS1=" & integer'image(ws) & " wrong " & integer'image(bad) & " of " & integer'image(30 * LEN) &
				", clk_sys per 100 bytes " & integer'image(clks * 100 / (30 * LEN)));
			writeline(output, l);
		end loop;
		mir := 0;
		for i in 0 to 16#BFF# loop
			poke(std_logic_vector(to_unsigned(16#7000# + i, 16)), (i * 7 + i / 256) mod 256);
		end loop;
		for i in 0 to 16#BFF# loop
			peek(16#6000# + i);
			if v /= std_logic_vector(to_unsigned((i * 7 + i / 256) mod 256, 8)) then mir := mir + 1; end if;
			peek(16#7000# + i);
			if v /= std_logic_vector(to_unsigned((i * 7 + i / 256) mod 256, 8)) then mir := mir + 1; end if;
		end loop;
		for i in 0 to 16#2F# loop poke(std_logic_vector(to_unsigned(16#7FC0# + i, 16)), 16#A5# - i); end loop;
		for i in 0 to 16#2F# loop
			peek(16#7F80# + i); if v /= std_logic_vector(to_unsigned(16#A5# - i, 8)) then mir := mir + 1; end if;
			peek(16#7FC0# + i); if v /= std_logic_vector(to_unsigned(16#A5# - i, 8)) then mir := mir + 1; end if;
		end loop;
		write(l, "cx4 mirrors: wrong reads " & integer'image(mir)); writeline(output, l);
		done <= true; std.env.finish;
	end process;
end architecture;
