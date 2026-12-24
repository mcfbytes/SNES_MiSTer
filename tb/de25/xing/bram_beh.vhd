-- T14a bench only: behavioural stand-ins for rtl/bram.vhd's entities (registered address, same-port new data).
-- No init files: the bench never reads a ROM these would hold. Needs ghdl -frelaxed for the shared variable.
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity spram_sz is
	generic (addr_width : integer := 8; data_width : integer := 8; numwords : integer := 2**8;
		mem_init_file : string := " "; mem_name : string := "MEM");
	port (clock : in std_logic; address : in std_logic_vector(addr_width-1 downto 0);
		data : in std_logic_vector(data_width-1 downto 0) := (others => '0'); enable : in std_logic := '1';
		wren : in std_logic := '0'; q : out std_logic_vector(data_width-1 downto 0); cs : in std_logic := '1');
end entity;
architecture beh of spram_sz is
	type m_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
	signal m : m_t := (others => (others => '0'));
	signal qi : std_logic_vector(data_width-1 downto 0) := (others => '0');
begin
	process(clock)
	begin
		if rising_edge(clock) and enable = '1' then
			if wren = '1' and cs = '1' then
				m(to_integer(unsigned(address))) <= data; qi <= data;
			else
				qi <= m(to_integer(unsigned(address)));
			end if;
		end if;
	end process;
	q <= qi when cs = '1' else (others => '1');
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
entity spram is
	generic (addr_width : integer := 8; data_width : integer := 8; mem_init_file : string := " "; mem_name : string := "MEM");
	port (clock : in std_logic; address : in std_logic_vector(addr_width-1 downto 0);
		data : in std_logic_vector(data_width-1 downto 0) := (others => '0'); enable : in std_logic := '1';
		wren : in std_logic := '0'; q : out std_logic_vector(data_width-1 downto 0); cs : in std_logic := '1');
end entity;
architecture beh of spram is
begin
	r : entity work.spram_sz generic map(addr_width, data_width, 2**addr_width, mem_init_file, mem_name)
		port map(clock, address, data, enable, wren, q, cs);
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
entity dpram_difclk is
	generic (addr_width_a : integer := 8; data_width_a : integer := 8; addr_width_b : integer := 8;
		data_width_b : integer := 8; mem_init_file : string := " ");
	port (clock0 : in std_logic; clock1 : in std_logic; clock2x : in std_logic := '0';
		address_a : in std_logic_vector(addr_width_a-1 downto 0); data_a : in std_logic_vector(data_width_a-1 downto 0) := (others => '0');
		enable_a : in std_logic := '1'; wren_a : in std_logic := '0'; q_a : out std_logic_vector(data_width_a-1 downto 0);
		cs_a : in std_logic := '1';
		address_b : in std_logic_vector(addr_width_b-1 downto 0) := (others => '0'); data_b : in std_logic_vector(data_width_b-1 downto 0) := (others => '0');
		enable_b : in std_logic := '1'; wren_b : in std_logic := '0'; q_b : out std_logic_vector(data_width_b-1 downto 0);
		cs_b : in std_logic := '1');
end entity;
architecture beh of dpram_difclk is
	constant NBITS : integer := (2**addr_width_a) * data_width_a;
	type bits_t is array(0 to NBITS-1) of std_logic;
	shared variable m : bits_t := (others => '0');
	signal qa : std_logic_vector(data_width_a-1 downto 0) := (others => '0');
	signal qb : std_logic_vector(data_width_b-1 downto 0) := (others => '0');
begin
	process(clock0)
		variable base : integer;
	begin
		if rising_edge(clock0) and enable_a = '1' then
			base := to_integer(unsigned(address_a)) * data_width_a;
			if wren_a = '1' and cs_a = '1' then
				for i in 0 to data_width_a-1 loop m(base + i) := data_a(i); end loop;
			end if;
			for i in 0 to data_width_a-1 loop qa(i) <= m(base + i); end loop;
		end if;
	end process;
	process(clock1)
		variable base : integer;
	begin
		if rising_edge(clock1) and enable_b = '1' then
			base := to_integer(unsigned(address_b)) * data_width_b;
			if wren_b = '1' and cs_b = '1' then
				for i in 0 to data_width_b-1 loop m(base + i) := data_b(i); end loop;
			end if;
			for i in 0 to data_width_b-1 loop qb(i) <= m(base + i); end loop;
		end if;
	end process;
	q_a <= qa when cs_a = '1' else (others => '1');
	q_b <= qb when cs_b = '1' else (others => '1');
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
entity dpram_dif is
	generic (addr_width_a : integer := 8; data_width_a : integer := 8; addr_width_b : integer := 8;
		data_width_b : integer := 8; mem_init_file : string := " ");
	port (clock : in std_logic;
		address_a : in std_logic_vector(addr_width_a-1 downto 0); data_a : in std_logic_vector(data_width_a-1 downto 0) := (others => '0');
		enable_a : in std_logic := '1'; wren_a : in std_logic := '0'; q_a : out std_logic_vector(data_width_a-1 downto 0);
		cs_a : in std_logic := '1';
		address_b : in std_logic_vector(addr_width_b-1 downto 0) := (others => '0'); data_b : in std_logic_vector(data_width_b-1 downto 0) := (others => '0');
		enable_b : in std_logic := '1'; wren_b : in std_logic := '0'; q_b : out std_logic_vector(data_width_b-1 downto 0);
		cs_b : in std_logic := '1');
end entity;
architecture beh of dpram_dif is
begin
	r : entity work.dpram_difclk generic map(addr_width_a, data_width_a, addr_width_b, data_width_b, mem_init_file)
		port map(clock, clock, '0', address_a, data_a, enable_a, wren_a, q_a, cs_a, address_b, data_b, enable_b, wren_b, q_b, cs_b);
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
entity dpram is
	generic (addr_width : integer := 8; data_width : integer := 8; mem_init_file : string := " ");
	port (clock : in std_logic;
		address_a : in std_logic_vector(addr_width-1 downto 0); data_a : in std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable_a : in std_logic := '1'; wren_a : in std_logic := '0'; q_a : out std_logic_vector(data_width-1 downto 0);
		cs_a : in std_logic := '1';
		address_b : in std_logic_vector(addr_width-1 downto 0) := (others => '0'); data_b : in std_logic_vector(data_width-1 downto 0) := (others => '0');
		enable_b : in std_logic := '1'; wren_b : in std_logic := '0'; q_b : out std_logic_vector(data_width-1 downto 0);
		cs_b : in std_logic := '1');
end entity;
architecture beh of dpram is
begin
	r : entity work.dpram_difclk generic map(addr_width, data_width, addr_width, data_width, mem_init_file)
		port map(clock, clock, '0', address_a, data_a, enable_a, wren_a, q_a, cs_a, address_b, data_b, enable_b, wren_b, q_b, cs_b);
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
entity SA1MULT is
	port (dataa : in std_logic_vector(15 downto 0); datab : in std_logic_vector(15 downto 0);
		result : out std_logic_vector(31 downto 0));
end entity;
architecture beh of SA1MULT is
begin
	result <= std_logic_vector(signed(dataa) * signed(datab));
end architecture;

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
entity cx4cache is
	port (clock : in std_logic; data : in std_logic_vector(7 downto 0); rdaddress : in std_logic_vector(8 downto 0);
		wraddress : in std_logic_vector(8 downto 0); wren : in std_logic := '0'; q : out std_logic_vector(7 downto 0));
end entity;
architecture beh of cx4cache is
	type m_t is array(0 to 511) of std_logic_vector(7 downto 0);
	signal m : m_t := (others => (others => '0'));
begin
	process(clock)
	begin
		if rising_edge(clock) and wren = '1' then m(to_integer(unsigned(wraddress))) <= data; end if;
	end process;
	q <= m(to_integer(unsigned(rdaddress)));
end architecture;
