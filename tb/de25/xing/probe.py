#!/usr/bin/env python3
# T14a bench only: copies internal signals into work.xing_probe in a scratch copy of the RTL (adds a use
# clause and concurrent assignments before the architecture's last "end"; no other change). Usage: probe.py RTLDIR
import sys, os
R = sys.argv[1]
P = {
    "CPU.vhd": ["cpu_clkf_ce <= INT_CLKF_CE;", "cpu_refreshed <= REFRESHED;", "cpu_p65_en <= P65_EN;",
                "cpu_rwn <= P65_R_WN;", "cpu_vpa <= P65_VPA;", "cpu_vda <= P65_VDA;", "cpu_di <= P65_DI;"],
    "chip/SA1/SA1.vhd": ["sa1_ce <= P65_CE;", "sa1_en <= P65_EN;", "sa1_rwn <= P65_R_WN;", "sa1_vpa <= P65_VPA;",
                         "sa1_vda <= P65_VDA;", "sa1_romacc <= SA1_ROM_ACCESS;", "sa1_di <= P65_DI;",
                         "sa1_do <= P65_DO;", "sa1_a <= P65_A;"],
    "chip/GSU/GSU.vhd": ["gsu_en <= EN;", "gsu_ron <= RON;", "gsu_romst <= ROMST;", "gsu_cnt <= ROM_ACCESS_CNT;"],
}
for f, lines in P.items():
    p = os.path.join(R, f)
    src = open(p).read().split("\n")
    e = max(i for i, l in enumerate(src) if l.strip().lower().startswith("end rtl"))
    src[e:e] = ["\twork.xing_probe." + l for l in lines]
    a = next(i for i, l in enumerate(src) if l.strip().lower().startswith("entity "))
    src[a:a] = ["library work;", "use work.xing_probe.all;"]
    open(p, "w").write("\n".join(src))
