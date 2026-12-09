-- T14a bench only: sdram_vis on gen_stim.py's stimulus; prints the control path per clk_mem, as port_tb.sv.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;
use IEEE.STD_LOGIC_TEXTIO.ALL;

entity port_tb is end entity;
architecture tb of port_tb is
	signal clk : std_logic := '0';
	signal addr0, addr1 : std_logic_vector(23 downto 0) := (others => '0');
	signal din0, din1, d0, d1, dqo, dqi : std_logic_vector(15 downto 0) := (others => '0');
	signal rd0, wr0, word0, rd1, wr1, rfs1, word1, dqe, idone : std_logic := '0';
	signal cmd : std_logic_vector(2 downto 0); signal A : std_logic_vector(12 downto 0);
	signal BA : std_logic_vector(1 downto 0); signal dbg : std_logic_vector(6 downto 0);
	signal done : boolean := false;
begin
	clk <= not clk after 5820 ps when not done;
	u : entity work.sdram_vis port map(clk, addr0, din0, d0, wr0, rd0, word0, addr1, din1, d1, wr1, rd1, rfs1, word1,
		cmd, A, BA, dqo, dqe, idone, dbg, dqi);
	process(clk)
		file f : text open read_mode is "stim.txt";
		variable l, o : line;
		variable ph : natural := 0;
		variable a0, a1 : std_logic_vector(23 downto 0); variable x0, x1 : std_logic_vector(15 downto 0);
		variable i : integer;
		variable b : std_logic_vector(0 to 6);
		function hx(v : std_logic_vector) return string is
			variable ll : line;
		begin
			hwrite(ll, v); return ll.all;
		end function;
	begin
		if rising_edge(clk) then
			if idone = '1' then
				write(o, cmd); write(o, ' '); write(o, hx("000" & A)); write(o, ' '); write(o, hx("00" & BA)); write(o, ' ');
				write(o, dqe); write(o, ' ');
				if dqe = '1' then write(o, hx(dqo)); else write(o, string'("0000")); end if;
				write(o, ' '); write(o, dbg(6)); write(o, ' '); write(o, dbg(5)); write(o, ' '); write(o, dbg(4));
				write(o, ' '); write(o, dbg(3 downto 2)); write(o, ' '); write(o, dbg(1)); write(o, ' '); write(o, dbg(0));
				writeline(output, o);
			end if;
			if ph = 0 then
				if endfile(f) then done <= true; else
					readline(f, l);
					hread(l, a0); hread(l, x0); read(l, i); b(0) := '0' when i = 0 else '1';
					read(l, i); b(1) := '0' when i = 0 else '1'; read(l, i); b(2) := '0' when i = 0 else '1';
					hread(l, a1); hread(l, x1);
					read(l, i); b(3) := '0' when i = 0 else '1'; read(l, i); b(4) := '0' when i = 0 else '1';
					read(l, i); b(5) := '0' when i = 0 else '1'; read(l, i); b(6) := '0' when i = 0 else '1';
					addr0 <= a0; din0 <= x0; rd0 <= b(0); wr0 <= b(1); word0 <= b(2);
					addr1 <= a1; din1 <= x1; rd1 <= b(3); wr1 <= b(4); rfs1 <= b(5); word1 <= b(6);
				end if;
			end if;
			ph := (ph + 1) mod 4;
		end if;
	end process;
end architecture;
