-- SPDX-License-Identifier: GPL-3.0-or-later
-- snes_mf_a5.vhd -- SA1MULT, SPC7110_FIFO and SPC7110_MULDIV's four entities, same names and ports, no megafunctions.
-- Listed in de25/files_de25.qip in place of those three files; cores in snes_mf_a5.sv (de25/WAVE1-NOTES.md, T10).

library ieee;
use ieee.std_logic_1164.all;

package snes_mf_a5_pkg is
	component snes_div_a5
		generic (IS_SIGNED : integer := 0);
		port (
			clock    : in  std_logic;
			numer    : in  std_logic_vector(31 downto 0);
			denom    : in  std_logic_vector(15 downto 0);
			quotient : out std_logic_vector(31 downto 0);
			remain   : out std_logic_vector(15 downto 0)
		);
	end component;

	component snes_fifo_a5
		generic (WIDTH : integer := 8; WIDTHU : integer := 5);
		port (
			clock : in  std_logic;
			aclr  : in  std_logic;
			sclr  : in  std_logic;
			data  : in  std_logic_vector(WIDTH-1 downto 0);
			wrreq : in  std_logic;
			rdreq : in  std_logic;
			q     : out std_logic_vector(WIDTH-1 downto 0);
			empty : out std_logic;
			full  : out std_logic;
			usedw : out std_logic_vector(WIDTHU-1 downto 0)
		);
	end component;
end package;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity SA1MULT is
	port (
		dataa  : in  std_logic_vector(15 downto 0);
		datab  : in  std_logic_vector(15 downto 0);
		result : out std_logic_vector(31 downto 0)
	);
end SA1MULT;

architecture a5 of SA1MULT is
begin
	result <= std_logic_vector(signed(dataa) * signed(datab));
end a5;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity SPC7110_UMULT is
	port (
		dataa  : in  std_logic_vector(15 downto 0);
		datab  : in  std_logic_vector(15 downto 0);
		result : out std_logic_vector(31 downto 0)
	);
end SPC7110_UMULT;

architecture a5 of SPC7110_UMULT is
begin
	result <= std_logic_vector(unsigned(dataa) * unsigned(datab));
end a5;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity SPC7110_SMULT is
	port (
		dataa  : in  std_logic_vector(15 downto 0);
		datab  : in  std_logic_vector(15 downto 0);
		result : out std_logic_vector(31 downto 0)
	);
end SPC7110_SMULT;

architecture a5 of SPC7110_SMULT is
begin
	result <= std_logic_vector(signed(dataa) * signed(datab));
end a5;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use work.snes_mf_a5_pkg.all;

entity SPC7110_UDIV is
	port (
		clock    : in  std_logic;
		denom    : in  std_logic_vector(15 downto 0);
		numer    : in  std_logic_vector(31 downto 0);
		quotient : out std_logic_vector(31 downto 0);
		remain   : out std_logic_vector(15 downto 0)
	);
end SPC7110_UDIV;

architecture a5 of SPC7110_UDIV is
begin
	div : snes_div_a5
		generic map (IS_SIGNED => 0)
		port map (clock => clock, numer => numer, denom => denom, quotient => quotient, remain => remain);
end a5;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use work.snes_mf_a5_pkg.all;

entity SPC7110_SDIV is
	port (
		clock    : in  std_logic;
		denom    : in  std_logic_vector(15 downto 0);
		numer    : in  std_logic_vector(31 downto 0);
		quotient : out std_logic_vector(31 downto 0);
		remain   : out std_logic_vector(15 downto 0)
	);
end SPC7110_SDIV;

architecture a5 of SPC7110_SDIV is
begin
	div : snes_div_a5
		generic map (IS_SIGNED => 1)
		port map (clock => clock, numer => numer, denom => denom, quotient => quotient, remain => remain);
end a5;

-----------------------------------------------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use work.snes_mf_a5_pkg.all;

entity SPC7110_FIFO is
	port (
		clock : in  std_logic;
		data  : in  std_logic_vector(7 downto 0);
		rdreq : in  std_logic;
		sclr  : in  std_logic;
		wrreq : in  std_logic;
		empty : out std_logic;
		full  : out std_logic;
		q     : out std_logic_vector(7 downto 0)
	);
end SPC7110_FIFO;

architecture a5 of SPC7110_FIFO is
begin
	fifo : snes_fifo_a5
		generic map (WIDTH => 8, WIDTHU => 5)
		port map (clock => clock, aclr => '0', sclr => sclr, data => data, wrreq => wrreq, rdreq => rdreq,
		          q => q, empty => empty, full => full, usedw => open);
end a5;
