-- T14a bench only: the SDRAM contents (banks 0 and 2, 2 MB each) and histogram helpers.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
use STD.TEXTIO.ALL;

package xing_pkg is
	constant TMEM : time := 11640 ps;
	constant TSYS : time := 4 * TMEM;

	type mem_t is protected
		procedure load(fname : string);
		-- w = word index a[22:1] of the controller's byte address; ch = 0 (bank 0/1) or 1 (bank 2/3)
		impure function get(ch : natural; w : natural) return natural;
		procedure put(ch : natural; w : natural; v : natural);
	end protected;

	type hist_t is array(0 to 63) of natural;
	procedure hadd(variable h : inout hist_t; v : integer);
	procedure hprint(name : string; h : hist_t);
	function hmin(h : hist_t) return integer;

	-- the word the controller's dout0/dout1 should show for a byte address and word flag
	function view(w16 : natural; a0 : std_logic; word : std_logic) return std_logic_vector;
end package;

package body xing_pkg is
	type mem_t is protected body
		type arr_t is array(0 to 2**21 - 1) of natural range 0 to 65535;
		type arr_p is access arr_t;
		variable m : arr_p := new arr_t;

		impure function idx(ch : natural; w : natural) return natural is
		begin
			assert w < 2**20 report "address outside the model's 2 MB per channel" severity failure;
			return ch * 2**20 + w;
		end function;

		procedure load(fname : string) is
			file f : text open read_mode is fname;
			variable l : line;
			variable v : std_logic_vector(15 downto 0);
			variable n : natural := 0;
		begin
			while not endfile(f) loop
				readline(f, l);
				hread(l, v);
				m(n) := to_integer(unsigned(v));
				n := n + 1;
			end loop;
			report "ROM words loaded: " & integer'image(n);
		end procedure;

		impure function get(ch : natural; w : natural) return natural is
		begin
			return m(idx(ch, w));
		end function;

		procedure put(ch : natural; w : natural; v : natural) is
		begin
			m(idx(ch, w)) := v;
		end procedure;
	end protected body;

	procedure hadd(variable h : inout hist_t; v : integer) is
	begin
		if v >= 0 and v <= 63 then h(v) := h(v) + 1; else h(63) := h(63) + 1; end if;
	end procedure;

	procedure hprint(name : string; h : hist_t) is
		variable l : line;
		variable any : boolean := false;
	begin
		write(l, name & ":");
		for i in h'range loop
			if h(i) /= 0 then
				any := true;
				if i = 63 then write(l, string'(" >=63:")); else write(l, " " & integer'image(i) & ":"); end if;
				write(l, integer'image(h(i)));
			end if;
		end loop;
		if not any then write(l, string'(" none")); end if;
		writeline(output, l);
	end procedure;

	function hmin(h : hist_t) return integer is
	begin
		for i in h'range loop
			if h(i) /= 0 then return i; end if;
		end loop;
		return -1;
	end function;

	function view(w16 : natural; a0 : std_logic; word : std_logic) return std_logic_vector is
		variable v : std_logic_vector(15 downto 0) := std_logic_vector(to_unsigned(w16, 16));
	begin
		if a0 = '1' and word = '0' then return v(15 downto 8) & v(15 downto 8); end if;
		return v;
	end function;
end package body;

library work;
use work.xing_pkg.all;
package xing_mem is
	shared variable MEM : mem_t;
end package;
