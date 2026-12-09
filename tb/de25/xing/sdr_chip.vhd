-- T14a bench only: SDR chip at the pins, zero delay, CL2. Registers a command one clk_mem after the
-- controller's pin registers load it; read data is on dq during exactly the cycle READ + 3T samples.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use work.xing_pkg.all;
use work.xing_mem.all;

entity sdr_chip is
	port (
		clk    : in  std_logic;
		p_cmd  : in  std_logic_vector(2 downto 0);
		p_a    : in  std_logic_vector(12 downto 0);
		p_ba   : in  std_logic_vector(1 downto 0);
		p_dq_o : in  std_logic_vector(15 downto 0);
		p_dq_e : in  std_logic;
		dq     : out std_logic_vector(15 downto 0);
		n_trrd1  : out natural;   -- ACTIVE on consecutive clocks (tRRD 12 ns > 1 clock)
		n_err    : out natural;   -- tRCD < 2, access to a closed bank, REFRESH with an open bank, tRFC < 7
		n_act    : out natural;
		n_rfs    : out natural
	);
end entity;

architecture beh of sdr_chip is
begin
	process(clk)
		type rowa is array(0 to 3) of natural;
		type ba is array(0 to 3) of boolean;
		type ia is array(0 to 3) of integer;
		variable row : rowa := (others => 0);
		variable open_b : ba := (others => false);
		variable act_cyc : ia := (others => -100);
		variable cyc : integer := 0;
		variable last_act, last_rfs : integer := -100;
		variable pend : boolean := false;
		variable pend_v : natural := 0;
		variable trrd, err, nact, nrfs : natural := 0;
		variable b, w, v, col : natural;
	begin
		if rising_edge(clk) then
			cyc := cyc + 1;
			-- data for a READ registered one clock ago
			if pend then
				dq <= std_logic_vector(to_unsigned(pend_v, 16));
				pend := false;
			else
				dq <= (others => 'X');
			end if;
			b := to_integer(unsigned(p_ba));
			case p_cmd is
				when "011" =>   -- ACTIVE
					if cyc - last_act = 1 then trrd := trrd + 1; end if;
					if cyc - last_rfs < 7 then err := err + 1; report "tRFC" severity warning; end if;
					last_act := cyc; nact := nact + 1;
					row(b) := to_integer(unsigned(p_a)); open_b(b) := true; act_cyc(b) := cyc;
				when "101" | "100" =>   -- READ / WRITE
					if not open_b(b) then err := err + 1; report "access to closed bank" severity warning; end if;
					if cyc - act_cyc(b) < 2 then err := err + 1; report "tRCD" severity warning; end if;
					col := to_integer(unsigned(p_a(8 downto 0)));
					w := col * 2**13 + row(b);
					if p_cmd = "101" then
						pend := true; pend_v := MEM.get(b / 2, w);
					else
						assert p_dq_e = '1' report "WRITE without DQ drive" severity failure;
						v := MEM.get(b / 2, w);
						if p_a(11) = '0' then v := (v / 256) * 256 + to_integer(unsigned(p_dq_o(7 downto 0))); end if;
						if p_a(12) = '0' then v := (v mod 256) + 256 * to_integer(unsigned(p_dq_o(15 downto 8))); end if;
						MEM.put(b / 2, w, v);
					end if;
					if p_a(10) = '1' then open_b(b) := false; end if;
				when "001" =>   -- AUTO REFRESH
					for i in 0 to 3 loop
						if open_b(i) then err := err + 1; report "REFRESH with an open bank" severity warning; end if;
					end loop;
					last_rfs := cyc; nrfs := nrfs + 1;
				when "010" =>   -- PRECHARGE (init)
					open_b := (others => false);
				when others => null;
			end case;
			n_trrd1 <= trrd; n_err <= err; n_act <= nact; n_rfs <= nrfs;
		end if;
	end process;
end architecture;
