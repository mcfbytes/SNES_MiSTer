-- T14a bench only: the real S-CPU (rtl/CPU.vhd), SWRAM and one mapper (SA-1, GSU or DSP/LoROM) on the
-- controller port of sdram_vis, wired as SNES.vhd/main.v/SNES.sv wire them; logs request spacing and latch edges.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;
use work.xing_pkg.all;
use work.xing_mem.all;
use work.GSU_PKG.all;
use work.xing_probe.all;

entity xing_tb is
	generic (
		MAPPER    : natural := 1;     -- 1 SA-1, 2 GSU, 3 DSP_LHRomMap (plain LoROM)
		TURBO     : std_logic := '0'; -- CPU Turbo (status[4])
		GSU_TURBO : std_logic := '0'; -- SuperFX Turbo (status[18])
		EXTRA0    : natural := 0;
		EXTRA1    : natural := 0;
		ROM_FILE  : string := "rom.hex";
		SIM_US    : natural := 2000
	);
end entity;

architecture tb of xing_tb is
	signal clk_mem, clk_sys : std_logic := '0';
	signal rst_n : std_logic := '0';
	signal done : boolean := false;

	-- S-CPU side (SNES.vhd names)
	signal CA : std_logic_vector(23 downto 0);
	signal CPURD_N, CPUWR_N, PARD_N, PAWR_N, RAMSEL_N, ROMSEL_N, REFRESH, SYSCLK, SYSCLKF_CE, SYSCLKR_CE : std_logic;
	signal PA, CPU_DO, CPU_DI, BUSA_DO, BUSB_DO, WRAM_DI, WRAM_DO, SNES_DO, MAP_DO : std_logic_vector(7 downto 0);
	signal BUSA_SEL, BUSB_SEL : std_logic;
	signal JPIO67 : std_logic_vector(7 downto 6);
	signal SNI_JOY : std_logic_vector(63 downto 0);
	signal JS, J1C, J2C : std_logic;

	-- memory buses (SNES.sv / main.v names)
	signal ROM_ADDR : std_logic_vector(23 downto 0) := (others => '0');
	signal ROM_Q, ROM_D16 : std_logic_vector(15 downto 0);
	signal ROM_OE_N, ROM_WE_N, ROM_WORD, ROM_CE_N : std_logic := '1';
	signal WRAM_ADDR : std_logic_vector(16 downto 0);
	signal WRAM_D, WRAM_Q : std_logic_vector(7 downto 0);
	signal WRAM_CE_N, WRAM_OE_N, WRAM_WE_N : std_logic;
	signal BSRAM_ADDR : std_logic_vector(19 downto 0);
	signal BSRAM_D, BSRAM_Q : std_logic_vector(7 downto 0);
	signal BSRAM_CE_N, BSRAM_OE_N, BSRAM_WE_N, BSRAM_WE : std_logic;
	signal READ_PULSE : std_logic := '0';
	signal rd0, wr0, rd1, wr1, rfs1 : std_logic;
	signal addr1 : std_logic_vector(23 downto 0);
	signal din1, dout1 : std_logic_vector(15 downto 0);

	-- pins
	signal p_cmd : std_logic_vector(2 downto 0);
	signal p_a : std_logic_vector(12 downto 0);
	signal p_ba : std_logic_vector(1 downto 0);
	signal p_dq_o, dq_in : std_logic_vector(15 downto 0);
	signal p_dq_e, init_done : std_logic;
	signal dbg : std_logic_vector(6 downto 0);
	signal n_trrd1, n_err, n_act, n_rfs : natural;

	-- request bookkeeping (clk_mem), read by the latch monitors
	signal t_r0n, t_rd1 : time := 0 ns;

	shared variable h_lat_scpu_rom, h_lat_scpu_wram, h_lat_sa1, h_lat_gsu : hist_t := (others => 0);
	shared variable n_stale_scpu_rom, n_stale_scpu_wram, n_stale_sa1, n_stale_gsu : natural := 0;
	shared variable trace : natural := 0;
	shared variable h_stale_lat : hist_t := (others => 0);
	shared variable sp_r0, sp_r0n, sp_c1, sp_10, sp_01, sp_p0, sp_p1, sp_r10 : hist_t := (others => 0);
	shared variable n_w0pair : natural := 0;
	shared variable n_paired, n_fall : natural := 0;

	procedure th(v : natural) is
	begin
		trace := (trace * 31 + v) mod 2147483629;
	end procedure;

	function i(v : std_logic_vector) return natural is
	begin
		if Is_X(v) then return 0; end if;
		return to_integer(unsigned(v));
	end function;
begin
	-- both clocks from one process so their rising edges share a delta (as from one PLL)
	process
		variable k : natural := 0;
	begin
		while not done loop
			clk_mem <= '1';
			if k mod 4 = 0 then clk_sys <= '1'; elsif k mod 4 = 2 then clk_sys <= '0'; end if;
			wait for TMEM / 2;
			clk_mem <= '0';
			wait for TMEM / 2;
			k := k + 1;
		end loop;
		wait;
	end process;

	process
	begin
		MEM.load(ROM_FILE);
		wait until init_done = '1';
		wait until rising_edge(clk_sys);
		rst_n <= '1';
		wait for SIM_US * 1 us;
		done <= true;
		wait;
	end process;

	------------------------------------------------------------------ S-CPU and SNES.vhd's bus glue
	u_cpu : entity work.SCPU port map(
		CLK => clk_sys, RST_N => rst_n, ENABLE => '1',
		CA => CA, CPURD_N => CPURD_N, CPUWR_N => CPUWR_N, PA => PA, PARD_N => PARD_N, PAWR_N => PAWR_N,
		DI => CPU_DI, DO => CPU_DO, RAMSEL_N => RAMSEL_N, ROMSEL_N => ROMSEL_N, JPIO67 => JPIO67, JPIO7_DI => '1',
		REFRESH => REFRESH, SYSCLK => SYSCLK, SYSCLKF_CE => SYSCLKF_CE, SYSCLKR_CE => SYSCLKR_CE,
		HBLANK => '0', VBLANK => '0', IRQ_N => '1', JOY1_DI => "11", JOY2_DI => "11",
		JOY_STRB => JS, JOY1_CLK => J1C, JOY2_CLK => J2C, SNI_JOY => SNI_JOY,
		TURBO => TURBO, SS_BUSY => '0', DBG_CPU_EN => '1');

	BUSA_SEL <= '1' when CA(22) = '0' and CA(15 downto 8) /= x"21" else
	            '1' when CA(23 downto 16) >= x"40" and CA(23 downto 16) <= x"7D" else
	            '1' when CA(23 downto 16) >= x"C0" else '0';
	BUSA_DO <= x"00" when CA(22) = '0' and (CA(15 downto 8) = x"40" or CA(15 downto 8) = x"42" or CA(15 downto 8) = x"43") else MAP_DO;
	BUSB_SEL <= '1' when PA(7) = '0' or PA(7 downto 2) = "100000" else '0';
	BUSB_DO <= WRAM_DO when PA(7 downto 2) = "100000" else x"00";   -- PPU and SMP absent
	CPU_DI <= WRAM_DO when RAMSEL_N = '0' else BUSA_DO when BUSA_SEL = '1' else BUSB_DO when BUSB_SEL = '1' else MAP_DO;
	WRAM_DI <= BUSA_DO when BUSA_SEL = '1' else BUSB_DO when PARD_N = '0' else CPU_DO;
	SNES_DO <= BUSB_DO when PARD_N = '0' else CPU_DO;

	u_wram : entity work.SWRAM port map(
		CLK => clk_sys, SYSCLK_CE => SYSCLKF_CE, RST_N => rst_n, ENABLE => '1',
		CA => CA, CPURD_N => CPURD_N, CPUWR_N => CPUWR_N, RAMSEL_N => RAMSEL_N,
		PA => PA, PARD_N => PARD_N, PAWR_N => PAWR_N, DI => WRAM_DI, DO => WRAM_DO,
		RAM_A => WRAM_ADDR, RAM_D => WRAM_D, RAM_Q => WRAM_Q, RAM_WE_N => WRAM_WE_N, RAM_CE_N => WRAM_CE_N,
		RAM_OE_N => WRAM_OE_N);

	BSRAM_WE <= not BSRAM_CE_N and not BSRAM_WE_N;
	u_bsram : entity work.spram generic map(18, 8) port map(
		clock => clk_sys, address => BSRAM_ADDR(17 downto 0), data => BSRAM_D, wren => BSRAM_WE, q => BSRAM_Q);

	------------------------------------------------------------------ mappers (main.v)
	g_sa1 : if MAPPER = 1 generate
		signal a23 : std_logic_vector(22 downto 0);
		signal irq, ma, s0, s1, s2, s3, s4 : std_logic;
		signal p65a : std_logic_vector(23 downto 0);
		signal p65do : std_logic_vector(7 downto 0);
	begin
		u_map : entity work.SA1Map port map(
			MCLK => clk_sys, RST_N => rst_n, ENABLE => '1', CA => CA, DI => SNES_DO, DO => MAP_DO,
			CPURD_N => CPURD_N, CPUWR_N => CPUWR_N, PA => PA, PARD_N => PARD_N, PAWR_N => PAWR_N,
			ROMSEL_N => ROMSEL_N, RAMSEL_N => RAMSEL_N, SYSCLKF_CE => SYSCLKF_CE, SYSCLKR_CE => SYSCLKR_CE,
			REFRESH => REFRESH, PAL => '0', IRQ_N => irq, ROM_ADDR => a23, ROM_Q => ROM_Q, ROM_CE_N => ROM_CE_N,
			ROM_OE_N => ROM_OE_N, ROM_WORD => ROM_WORD, BSRAM_ADDR => BSRAM_ADDR, BSRAM_D => BSRAM_D,
			BSRAM_Q => BSRAM_Q, BSRAM_CE_N => BSRAM_CE_N, BSRAM_OE_N => BSRAM_OE_N, BSRAM_WE_N => BSRAM_WE_N,
			MAP_ACTIVE => ma, MAP_CTRL => x"60", ROM_MASK => x"0FFFFF", BSRAM_MASK => x"03FFFF",
			SA1_P65_A => p65a, SA1_P65_DO => p65do, SA1_P65_RD_N => s0, SA1_P65_WR_N => s1,
			SS_BUSY => '0', SS_SA1_ROMSEL => s3, SS_SNS_ROMSEL => s4);
		ROM_ADDR <= '0' & a23; ROM_WE_N <= '1'; ROM_D16 <= (others => '0');

		mon : block
		begin
			process(clk_sys)
				variable lat : integer;
				variable ideal : std_logic_vector(15 downto 0);
			begin
				if rising_edge(clk_sys) and rst_n = '1' and sa1_ce = '1' and sa1_en = '1' and (sa1_vpa or sa1_vda) = '1' then
					if sa1_rwn = '1' and sa1_romacc = '1' then
						lat := (now - t_r0n) / TMEM;
						hadd(h_lat_sa1, lat);
						ideal := view(MEM.get(0, i(ROM_ADDR(23 downto 1))), ROM_ADDR(0), ROM_WORD);
						if ROM_Q /= ideal then n_stale_sa1 := n_stale_sa1 + 1; hadd(h_stale_lat, lat); end if;
						th(i(sa1_di));
					elsif sa1_rwn = '0' then
						th(i(sa1_a)); th(i(sa1_do));
					end if;
				end if;
			end process;
		end block;
	end generate;

	g_gsu : if MAPPER = 2 generate
		signal a23 : std_logic_vector(22 downto 0);
		signal irq, ma : std_logic;
		signal ssdo : std_logic_vector(7 downto 0);
	begin
		u_map : entity work.GSUMap port map(
			MCLK => clk_sys, RST_N => rst_n, ENABLE => '1', CA => CA, DI => SNES_DO, DO => MAP_DO,
			CPURD_N => CPURD_N, CPUWR_N => CPUWR_N, PA => PA, PARD_N => PARD_N, PAWR_N => PAWR_N,
			ROMSEL_N => ROMSEL_N, RAMSEL_N => RAMSEL_N, SYSCLKF_CE => SYSCLKF_CE, SYSCLKR_CE => SYSCLKR_CE,
			REFRESH => REFRESH, IRQ_N => irq, ROM_ADDR => a23, ROM_Q => ROM_Q, ROM_CE_N => ROM_CE_N,
			ROM_OE_N => ROM_OE_N, ROM_WORD => ROM_WORD, BSRAM_ADDR => BSRAM_ADDR, BSRAM_D => BSRAM_D,
			BSRAM_Q => BSRAM_Q, BSRAM_CE_N => BSRAM_CE_N, BSRAM_OE_N => BSRAM_OE_N, BSRAM_WE_N => BSRAM_WE_N,
			MAP_ACTIVE => ma, MAP_CTRL => x"70", ROM_MASK => x"0FFFFF", BSRAM_MASK => x"00FFFF",
			TURBO => GSU_TURBO, FASTROM => '1', SS_BUSY => '0', SS_WR => '0', SS_DO => ssdo);
		ROM_ADDR <= '0' & a23; ROM_WE_N <= '1'; ROM_D16 <= (others => '0');

		mon : block
		begin
			process(clk_sys)
				variable lat : integer;
				variable ideal : std_logic_vector(15 downto 0);
			begin
				if rising_edge(clk_sys) and rst_n = '1' and gsu_en = '1' and gsu_ron = '1' and gsu_cnt = 0 and
					(gsu_romst = ROMST_LOAD or gsu_romst = ROMST_FETCH or gsu_romst = ROMST_CACHE) then
					lat := (now - t_r0n) / TMEM;
					hadd(h_lat_gsu, lat);
					ideal := view(MEM.get(0, i(ROM_ADDR(23 downto 1))), ROM_ADDR(0), ROM_WORD);
					if ROM_Q(7 downto 0) /= ideal(7 downto 0) then n_stale_gsu := n_stale_gsu + 1; hadd(h_stale_lat, lat); end if;
					th(i(ROM_Q(7 downto 0)));
				end if;
			end process;
		end block;
	end generate;

	g_dlh : if MAPPER = 3 generate
		signal irq, ma : std_logic;
		signal ssdo : std_logic_vector(7 downto 0);
	begin
		u_map : entity work.DSP_LHRomMap generic map(USE_DSPn => '0') port map(
			MCLK => clk_sys, RST_N => rst_n, ENABLE => '1', CA => CA, DI => SNES_DO, DO => MAP_DO,
			CPURD_N => CPURD_N, CPUWR_N => CPUWR_N, PA => PA, PARD_N => PARD_N, PAWR_N => PAWR_N,
			ROMSEL_N => ROMSEL_N, RAMSEL_N => RAMSEL_N, SYSCLKF_CE => SYSCLKF_CE, SYSCLKR_CE => SYSCLKR_CE,
			REFRESH => REFRESH, IRQ_N => irq, ROM_ADDR => ROM_ADDR, ROM_Q => ROM_Q, ROM_CE_N => ROM_CE_N,
			ROM_OE_N => ROM_OE_N, ROM_WORD => ROM_WORD, BSRAM_ADDR => BSRAM_ADDR, BSRAM_D => BSRAM_D,
			BSRAM_Q => BSRAM_Q, BSRAM_CE_N => BSRAM_CE_N, BSRAM_OE_N => BSRAM_OE_N, BSRAM_WE_N => BSRAM_WE_N,
			MAP_ACTIVE => ma, MAP_CTRL => x"00", ROM_MASK => x"0FFFFF", BSRAM_MASK => x"000000",
			EXT_RTC => (others => '0'), CC_DIP => x"00", SS_BUSY => '0', SS_RAM_A => (others => '0'),
			SS_DSPN_RAM_SEL => '0', SS_DSPN_REGS_SEL => '0', SS_DI => x"00", SS_DO => ssdo);
		ROM_WE_N <= '1'; ROM_D16 <= (others => '0');
	end generate;

	------------------------------------------------------------------ SNES.sv's controller hook-up (no download)
	process(clk_sys)
	begin
		if rising_edge(clk_sys) then READ_PULSE <= SYSCLKR_CE; end if;
	end process;
	rd0  <= '0' when rst_n = '0' else not ROM_OE_N;
	wr0  <= not ROM_WE_N;
	rd1  <= not WRAM_CE_N and not WRAM_OE_N and READ_PULSE;
	wr1  <= not WRAM_CE_N and not WRAM_WE_N and SYSCLKF_CE;
	rfs1 <= REFRESH;
	addr1 <= "0000000" & WRAM_ADDR;
	din1 <= x"00" & WRAM_D;
	WRAM_Q <= dout1(7 downto 0);

	u_ctl : entity work.sdram_vis generic map(EXTRA0 => EXTRA0, EXTRA1 => EXTRA1) port map(
		clk => clk_mem, addr0 => ROM_ADDR, din0 => ROM_D16, dout0 => ROM_Q, wr0 => wr0, rd0 => rd0, word0 => ROM_WORD,
		addr1 => addr1, din1 => din1, dout1 => dout1, wr1 => wr1, rd1 => rd1, rfs1 => rfs1, word1 => '0',
		p_cmd => p_cmd, p_a => p_a, p_ba => p_ba, p_dq_o => p_dq_o, p_dq_e => p_dq_e, init_done_o => init_done,
		dbg => dbg, dq_in => dq_in);
	u_chip : entity work.sdr_chip port map(clk_mem, p_cmd, p_a, p_ba, p_dq_o, p_dq_e, dq_in, n_trrd1, n_err, n_act, n_rfs);

	------------------------------------------------------------------ request edges, as the controller sees them
	process(clk_mem)
		variable q_rd0, q_rd1, q_wr0, q_wr1 : std_logic := '0';
		variable stored : std_logic_vector(23 downto 1) := (others => '0');
		variable t, t_r0, t_c1, t_p, t_w0, t_r1 : time := -1 ms;
		variable e0, e1, ew0, nw : boolean;
		variable ph : natural;
		variable l : line;
	begin
		if rising_edge(clk_mem) and rst_n = '1' and init_done = '1' then
			e0 := rd0 = '1' and q_rd0 = '0';
			e1 := (rd1 = '1' and q_rd1 = '0') or (wr1 = '1' and q_wr1 = '0');
			ew0 := wr0 = '1' and q_wr0 = '0';
			t := now - TMEM;                          -- the edge at which the strobe rose
			ph := (t / TMEM) mod 4;                   -- 0: clk_sys rising, 2: falling
			if e0 or e1 or ew0 then
				if ph /= 0 then report "request strobe rose at clk_mem phase " & integer'image(ph) & " of clk_sys" severity warning; end if;
			end if;
			if e0 then
				nw := ROM_ADDR(23 downto 1) /= stored;
				hadd(sp_r0, (t - t_r0) / TMEM);
				if nw then hadd(sp_r0n, (t - t_r0n) / TMEM); t_r0n <= t; end if;
				hadd(sp_p0, (t - t_p) / TMEM);
				hadd(sp_10, (t - t_c1) / TMEM);
				hadd(sp_r10, (t - t_r1) / TMEM);
				t_r0 := t;
				stored := ROM_ADDR(23 downto 1);
				if ph = 2 then n_fall := n_fall + 1; end if;
			end if;
			if ew0 then stored := ROM_ADDR(23 downto 1); t_w0 := t; end if;
			if e1 then
				hadd(sp_c1, (t - t_c1) / TMEM);
				hadd(sp_p1, (t - t_p) / TMEM);
				hadd(sp_01, (t - t_r0) / TMEM);
				t_c1 := t;
				if rd1 = '1' and q_rd1 = '0' then t_rd1 <= t; t_r1 := t; end if;
			end if;
			if ew0 and e1 then n_w0pair := n_w0pair + 1; end if;
			if e0 and e1 then
				n_paired := n_paired + 1;
				t_p := t;
			end if;
			q_rd0 := rd0; q_rd1 := rd1; q_wr0 := wr0; q_wr1 := wr1;
		end if;
	end process;

	------------------------------------------------------------------ the S-CPU's data latch (65C816 CE)
	mon_cpu : block
	begin
		process(clk_sys)
			variable lat : integer;
			variable ideal : std_logic_vector(15 downto 0);
		begin
			if rising_edge(clk_sys) and rst_n = '1' and cpu_clkf_ce = '1' then
				if cpu_refreshed = '0' and cpu_p65_en = '1' and (cpu_vpa or cpu_vda) = '1' and cpu_rwn = '1' then
					if ROMSEL_N = '0' and CPURD_N = '0' then
						lat := (now - t_r0n) / TMEM;
						hadd(h_lat_scpu_rom, lat);
						ideal := view(MEM.get(0, i(ROM_ADDR(23 downto 1))), ROM_ADDR(0), ROM_WORD);
						if ROM_Q /= ideal then n_stale_scpu_rom := n_stale_scpu_rom + 1; hadd(h_stale_lat, lat); end if;
					elsif RAMSEL_N = '0' and CPURD_N = '0' then
						lat := (now - t_rd1) / TMEM;
						hadd(h_lat_scpu_wram, lat);
						ideal := view(MEM.get(1, i(addr1(23 downto 1))), addr1(0), '0');
						if WRAM_Q /= ideal(7 downto 0) then n_stale_scpu_wram := n_stale_scpu_wram + 1; end if;
					end if;
					th(i(cpu_di));
				end if;
				if CPUWR_N = '0' or PAWR_N = '0' then th(i(CA)); th(i(SNES_DO)); end if;
			end if;
		end process;
	end block;

	------------------------------------------------------------------ report
	process
		variable l : line;
	begin
		wait until done;
		write(l, "RUN mapper=" & integer'image(MAPPER) & " turbo=" & std_logic'image(TURBO) & " gsu_turbo=" &
			std_logic'image(GSU_TURBO) & " extra0=" & integer'image(EXTRA0) & " extra1=" & integer'image(EXTRA1));
		writeline(output, l);
		hprint("spacing rd0->rd0 (any)", sp_r0);
		hprint("spacing new-word rd0->new-word rd0", sp_r0n);
		hprint("spacing ch1->ch1", sp_c1);
		hprint("spacing ch0 rise after ch1 rise", sp_10);
		hprint("spacing ch1 rise after ch0 rise", sp_01);
		hprint("spacing rd0 rise after rd1 rise", sp_r10);
		hprint("spacing paired->next rd0", sp_p0);
		hprint("spacing paired->next ch1", sp_p1);
		write(l, "paired edges " & integer'image(n_paired) & ", rd0 on falling clk_sys edge " & integer'image(n_fall) & ", ch0 write paired with ch1 " & integer'image(n_w0pair));
		writeline(output, l);
		hprint("latch S-CPU ROM (clk_mem after new-word rd0)", h_lat_scpu_rom);
		hprint("latch S-CPU WRAM (clk_mem after rd1)", h_lat_scpu_wram);
		hprint("latch SA-1 ROM", h_lat_sa1);
		hprint("latch GSU ROM", h_lat_gsu);
		hprint("stale latches by latency", h_stale_lat);
		write(l, "stale: scpu_rom " & integer'image(n_stale_scpu_rom) & " scpu_wram " & integer'image(n_stale_scpu_wram) &
			" sa1 " & integer'image(n_stale_sa1) & " gsu " & integer'image(n_stale_gsu));
		writeline(output, l);
		write(l, "chip: ACTIVE " & integer'image(n_act) & " REFRESH " & integer'image(n_rfs) & " tRRD=1clk " &
			integer'image(n_trrd1) & " errors " & integer'image(n_err));
		writeline(output, l);
		write(l, "trace " & integer'image(trace));
		writeline(output, l);
		std.env.finish;
	end process;
end architecture;
