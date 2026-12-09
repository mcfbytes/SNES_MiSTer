-- T14a bench only: rtl/sdram.sv (SNI tied off) ported line for line, with a pin-level chip model.
-- EXTRA0/EXTRA1 delay dout0/dout1 by whole clk_mem cycles; xing_port.sh checks the port against sdram.sv.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity sdram_vis is
	generic (
		EXTRA0 : natural := 0;
		EXTRA1 : natural := 0
	);
	port (
		clk    : in  std_logic;
		addr0  : in  std_logic_vector(23 downto 0);
		din0   : in  std_logic_vector(15 downto 0);
		dout0  : out std_logic_vector(15 downto 0);
		wr0    : in  std_logic;
		rd0    : in  std_logic;
		word0  : in  std_logic;
		addr1  : in  std_logic_vector(23 downto 0);
		din1   : in  std_logic_vector(15 downto 0);
		dout1  : out std_logic_vector(15 downto 0);
		wr1    : in  std_logic;
		rd1    : in  std_logic;
		rfs1   : in  std_logic;
		word1  : in  std_logic;
		-- pins, for the port check and the chip model
		p_cmd  : out std_logic_vector(2 downto 0);  -- nRAS nCAS nWE
		p_a    : out std_logic_vector(12 downto 0);
		p_ba   : out std_logic_vector(1 downto 0);
		p_dq_o : out std_logic_vector(15 downto 0);
		p_dq_e : out std_logic;
		init_done_o : out std_logic;
		dbg    : out std_logic_vector(6 downto 0);  -- data_read, data_read0_new, out_read, out_bank(1:0), word0, word1
		-- chip-side data (driven by the chip model)
		dq_in  : in  std_logic_vector(15 downto 0)
	);
end entity;

architecture rtl of sdram_vis is
	constant STATE_IDLE  : unsigned(2 downto 0) := "000";
	constant STATE_START : unsigned(2 downto 0) := "001";
	constant STATE_CONT  : unsigned(2 downto 0) := "010";
	constant STATE_LAST  : unsigned(2 downto 0) := "101";
	constant MODE_NORMAL : std_logic_vector(1 downto 0) := "00";
	constant MODE_RESET  : std_logic_vector(1 downto 0) := "01";
	constant MODE_LDM    : std_logic_vector(1 downto 0) := "10";
	constant MODE_PRE    : std_logic_vector(1 downto 0) := "11";
	constant CTRL_IDLE : std_logic_vector(1 downto 0) := "00";
	constant CTRL_RAS  : std_logic_vector(1 downto 0) := "01";
	constant CTRL_CAS  : std_logic_vector(1 downto 0) := "10";
	constant MODEW : std_logic_vector(12 downto 0) := "000" & '1' & "00" & "010" & '0' & "000";

	type state_t is record
		CMD  : std_logic_vector(1 downto 0);
		BANK : std_logic_vector(1 downto 0);
		ADDR : std_logic_vector(22 downto 0);
		DATA : std_logic_vector(15 downto 0);
		RD   : std_logic;
		WE   : std_logic;
		BE   : std_logic_vector(1 downto 0);
		RFS  : std_logic;
	end record;
	constant S_ZERO : state_t := ("00", "00", (others => '0'), (others => '0'), '0', '0', "00", '0');
	type state_a is array(1 to 4) of state_t;

	signal init_state : unsigned(2 downto 0) := "000";
	signal mode       : std_logic_vector(1 downto 0) := "00";
	signal init_done  : std_logic := '0';
	signal rst_cnt    : unsigned(4 downto 0) := "11111";

	signal st0  : state_t;
	signal st   : state_a;
	signal st_num : unsigned(3 downto 0);
	type a24 is array(0 to 1) of std_logic_vector(23 downto 0);
	type a16 is array(0 to 1) of std_logic_vector(15 downto 0);
	signal addr : a24;
	signal din  : a16;
	signal word, rd_f, wr_f : std_logic_vector(0 to 1);
	signal rfs : std_logic;
	signal old_rd0, old_rd1, old_wr0, old_wr1 : std_logic;
	signal raw_req_test : std_logic;

	signal SDRAM_A  : std_logic_vector(12 downto 0);
	signal SDRAM_BA : std_logic_vector(1 downto 0);
	signal ncmd     : std_logic_vector(2 downto 0);
	signal dq_o     : std_logic_vector(15 downto 0);
	signal dq_e     : std_logic;

	signal rbuf, dbuf0, dbuf1 : std_logic_vector(15 downto 0);
	signal data_read0_new : std_logic;
	type hist_t is array(0 to 15) of std_logic_vector(15 downto 0);
	signal h0, h1 : hist_t;
	signal dtemp0_now, dtemp0, db1 : std_logic_vector(15 downto 0);
begin
	init_done_o <= init_done;
	dbg <= st(3).RD & data_read0_new & st(4).RD & st(4).BANK & word(0) & word(1);
	raw_req_test <= '1' when addr(0)(23 downto 1) /= addr0(23 downto 1) else '0';

	-- initialization
	process(clk)
	begin
		if rising_edge(clk) then
			if mode /= MODE_NORMAL or init_state /= STATE_IDLE or rst_cnt /= 0 then
				init_state <= init_state + 1;
				if init_state = STATE_LAST then init_state <= STATE_IDLE; end if;
			end if;
			if init_state = STATE_LAST then
				if rst_cnt /= 0 then
					rst_cnt <= rst_cnt - 1;
					if rst_cnt = 15 then mode <= MODE_PRE;
					elsif rst_cnt = 4 then mode <= MODE_LDM;
					else mode <= MODE_RESET; end if;
				else
					mode <= MODE_NORMAL;
					init_done <= '1';
				end if;
			end if;
		end if;
	end process;

	process(clk)
		variable rd0e, rd1e, wr0e, wr1e : boolean;
	begin
		if rising_edge(clk) then
			if init_done = '0' then
				st_num <= x"8";
				rd_f <= "00"; wr_f <= "00"; rfs <= '0';
			else
				rd0e := rd0 = '1' and old_rd0 = '0';
				rd1e := rd1 = '1' and old_rd1 = '0';
				wr0e := wr0 = '1' and old_wr0 = '0';
				wr1e := wr1 = '1' and old_wr1 = '0';
				if st_num < 8 then st_num <= st_num + 1; end if;
				if st_num = 3 then rd_f <= "00"; rfs <= '0'; end if;
				if st_num = 7 then wr_f <= "00"; end if;
				old_rd0 <= rd0; old_rd1 <= rd1; old_wr0 <= wr0; old_wr1 <= wr1;
				if wr0e then
					addr(0) <= addr0; din(0) <= din0; word(0) <= word0;
					rd_f(0) <= '0'; wr_f(0) <= '1'; st_num <= x"5";
				end if;
				if wr1e then
					addr(1) <= addr1; din(1) <= din1; word(1) <= word1;
					rd_f(1) <= '0'; wr_f(1) <= '1'; st_num <= x"5";
				end if;
				if rd0e then
					wr_f(0) <= '0';
					addr(0) <= addr0; word(0) <= word0;
					rd_f(0) <= raw_req_test;
					rfs <= (not raw_req_test) and rfs1;
					if raw_req_test = '1' or rfs1 = '1' then st_num <= x"1"; end if;
				end if;
				if rd1e then
					addr(1) <= addr1; word(1) <= word1;
					rd_f(1) <= '1'; wr_f(1) <= '0'; st_num <= x"1";
				end if;
				if wr0e or wr1e or rd1e or rd_f(1) = '1' or wr_f(0) = '1' or wr_f(1) = '1' then
					rfs <= '0';
				end if;
			end if;
		end if;
	end process;

	process(all)
		variable s : state_t;
	begin
		s := S_ZERO;
		if init_done = '0' then
			if init_state = STATE_START then s.CMD := CTRL_RAS;
			elsif init_state = STATE_CONT then s.CMD := CTRL_CAS;
			else s.CMD := CTRL_IDLE; end if;
			s.RFS := '1';
		else
			if rd0 = '1' and old_rd0 = '0' then
				if raw_req_test = '1' then s.CMD := CTRL_RAS; else s.CMD := CTRL_IDLE; end if;
				s.ADDR := addr0(22 downto 0); s.BANK := '0' & addr0(23);
			elsif wr0 = '1' and old_wr0 = '0' and rd0 = '0' then
				s.CMD := CTRL_RAS; s.ADDR := addr0(22 downto 0); s.BANK := '0' & addr0(23);
			else
				case to_integer(st_num(2 downto 0)) is
					when 1 =>
						if rd_f(1) = '1' or rfs = '1' then s.CMD := CTRL_RAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(1)(22 downto 0); s.BANK := '1' & addr(1)(23); s.RFS := rfs;
					when 2 =>
						if rd_f(0) = '1' and rfs = '0' then s.CMD := CTRL_CAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(0)(22 downto 0); s.RD := rd_f(0) and not rfs; s.BANK := '0' & addr(0)(23);
					when 3 =>
						if rd_f(1) = '1' then s.CMD := CTRL_CAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(1)(22 downto 0); s.RD := rd_f(1); s.BANK := '1' & addr(1)(23);
					when 4 =>
						if wr_f(0) = '1' then s.CMD := CTRL_RAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(0)(22 downto 0); s.BANK := '0' & addr(0)(23);
					when 5 =>
						if wr_f(1) = '1' then s.CMD := CTRL_RAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(1)(22 downto 0); s.BANK := '1' & addr(1)(23);
					when 6 =>
						if wr_f(0) = '1' then s.CMD := CTRL_CAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(0)(22 downto 0);
						if word(0) = '1' then s.DATA := din(0); else s.DATA := din(0)(7 downto 0) & din(0)(7 downto 0); end if;
						s.WE := wr_f(0);
						if word(0) = '1' then s.BE := "11"; else s.BE := addr(0)(0) & not addr(0)(0); end if;
						s.BANK := '0' & addr(0)(23);
					when 7 =>
						if wr_f(1) = '1' then s.CMD := CTRL_CAS; else s.CMD := CTRL_IDLE; end if;
						s.ADDR := addr(1)(22 downto 0);
						if word(1) = '1' then s.DATA := din(1); else s.DATA := din(1)(7 downto 0) & din(1)(7 downto 0); end if;
						s.WE := wr_f(1);
						if word(1) = '1' then s.BE := "11"; else s.BE := addr(1)(0) & not addr(1)(0); end if;
						s.BANK := '1' & addr(1)(23);
					when others => null;
				end case;
			end if;
		end if;
		st0 <= s;
	end process;

	process(clk)
	begin
		if rising_edge(clk) then
			st(1) <= st0; st(2) <= st(1); st(3) <= st(2); st(4) <= st(3);
		end if;
	end process;

	-- pin registers
	process(clk)
		variable dqm : std_logic_vector(1 downto 0);
	begin
		if rising_edge(clk) then
			if st0.CMD = CTRL_RAS or st0.CMD = CTRL_CAS then
				if mode = MODE_NORMAL then SDRAM_BA <= st0.BANK; else SDRAM_BA <= "00"; end if;
			end if;
			ncmd <= "111";
			if mode = MODE_NORMAL and st0.CMD = CTRL_RAS and st0.RFS = '0' then ncmd <= "011";
			elsif mode = MODE_NORMAL and st0.CMD = CTRL_RAS and st0.RFS = '1' then ncmd <= "001";
			elsif mode = MODE_NORMAL and st0.CMD = CTRL_CAS and init_done = '1' and st0.RFS = '0' and st0.WE = '1' then ncmd <= "100";
			elsif mode = MODE_NORMAL and st0.CMD = CTRL_CAS and init_done = '1' and st0.RFS = '0' and st0.WE = '0' then ncmd <= "101";
			elsif mode = MODE_LDM and st0.CMD = CTRL_RAS then ncmd <= "000";
			elsif mode = MODE_PRE and st0.CMD = CTRL_RAS then ncmd <= "010";
			end if;
			dq_e <= '0';
			if mode = MODE_NORMAL and st0.CMD = CTRL_CAS and init_done = '1' and st0.RFS = '0' and st0.WE = '1' then
				dq_o <= st0.DATA; dq_e <= '1';
			end if;
			dqm := not st0.BE;
			if mode = MODE_NORMAL then
				if st0.CMD = CTRL_RAS then SDRAM_A <= st0.ADDR(13 downto 1);
				elsif st0.CMD = CTRL_CAS and st0.WE = '0' then SDRAM_A <= "00" & "10" & st0.ADDR(22 downto 14);
				elsif st0.CMD = CTRL_CAS and st0.WE = '1' then SDRAM_A <= dqm & "10" & st0.ADDR(22 downto 14);
				end if;
			elsif mode = MODE_LDM and st0.CMD = CTRL_RAS then SDRAM_A <= MODEW;
			elsif mode = MODE_PRE and st0.CMD = CTRL_RAS then SDRAM_A <= "0010000000000";
			else SDRAM_A <= (others => '0');
			end if;
		end if;
	end process;
	p_cmd <= ncmd; p_a <= SDRAM_A; p_ba <= SDRAM_BA; p_dq_o <= dq_o; p_dq_e <= dq_e;

	-- return path, as sdram.sv:423-441
	process(clk)
	begin
		if rising_edge(clk) then
			if st(3).RD = '1' then rbuf <= dq_in; end if;
			data_read0_new <= '0';
			if st(3).RD = '1' and st(3).BANK(1) = '0' and st(3).RFS = '0' then data_read0_new <= '1'; end if;
			if st(4).RD = '1' then
				if st(4).BANK(1) = '0' then dbuf0 <= rbuf; else dbuf1 <= rbuf; end if;
			end if;
		end if;
	end process;
	dtemp0_now <= rbuf when data_read0_new = '1' else dbuf0;

	-- EXTRA delay of the visible words (bench knob; 0 = the controller as written)
	process(clk)
	begin
		if rising_edge(clk) then
			h0(0) <= dtemp0_now; h1(0) <= dbuf1;
			for i in 1 to 15 loop h0(i) <= h0(i-1); h1(i) <= h1(i-1); end loop;
		end if;
	end process;
	g0a : if EXTRA0 = 0 generate dtemp0 <= dtemp0_now; end generate;
	g0b : if EXTRA0 > 0 generate dtemp0 <= h0(EXTRA0-1); end generate;
	g1a : if EXTRA1 = 0 generate db1 <= dbuf1; end generate;
	g1b : if EXTRA1 > 0 generate db1 <= h1(EXTRA1-1); end generate;

	dout0 <= dtemp0(15 downto 8) & dtemp0(15 downto 8) when addr0(0) = '1' and word(0) = '0' else dtemp0;
	dout1 <= db1(15 downto 8) & db1(15 downto 8) when addr1(0) = '1' and word(1) = '0' else db1;
end architecture;
