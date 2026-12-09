-- T14a bench only: internal signals of the S-CPU, SA-1 and GSU, copied out by probe.py's lines (GHDL's
-- external names fail at run time here: "NULL access dereferenced").
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;
package xing_probe is
	signal cpu_clkf_ce, cpu_refreshed, cpu_p65_en, cpu_rwn, cpu_vpa, cpu_vda : std_logic;
	signal cpu_di : std_logic_vector(7 downto 0);
	signal sa1_ce, sa1_en, sa1_rwn, sa1_vpa, sa1_vda, sa1_romacc : std_logic;
	signal sa1_di, sa1_do : std_logic_vector(7 downto 0);
	signal sa1_a : std_logic_vector(23 downto 0);
	signal gsu_en, gsu_ron : std_logic;
	signal gsu_romst : std_logic_vector(2 downto 0);
	signal gsu_cnt : unsigned(2 downto 0);
end package;
