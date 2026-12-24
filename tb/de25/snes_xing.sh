#!/bin/bash
# T14a: SDRAM crossing audit benches (see de25/SDRAM-AUDIT.md). Usage: snes_xing.sh [SCRATCH] [REV]
# REV must hold upstream's 03fd652 (SCPU's JPIO7_DI). Port check: rtl/sdram.sv (Verilator) against xing/sdram_vis.vhd (GHDL); then the core-side GHDL
# matrix, and the CX4's ROM DMA at every WS1 (a wrong byte: the RAM differs from the ROM) and its RAM/GPR mirrors.
set -e
export PATH=/mnt/source/tools/oss-cad-suite/bin:$PATH
X=$(cd "$(dirname "$0")/xing" && pwd)
REPO=$(cd "$X/../../.." && pwd)
S=${1:-/mnt/source/scratch-snes-xing}
REV=${2:-HEAD}
F="--std=08 -frelaxed -fsynopsys -Wno-hide -Wno-shared -Wno-elaboration"
rm -rf "$S"; mkdir -p "$S"; cd "$S"
git -C "$REPO" archive "$REV" rtl | tar -x

# 1. controller port: same stimulus, same per-clk_mem control trace from the first ch1 ACTIVE on
python3 "$X/gen_stim.py" 200000 7 > stim.txt
verilator --binary --timing -Wno-fatal -Wno-lint -Wno-style --top-module port_tb -Mdir vobj \
	"$X/port_tb.sv" rtl/sdram.sv -o psim > verilator.log 2>&1
./vobj/psim | grep -E '^[01]{3} ' > v.out
mkdir -p gport; (cd gport; ln -sf ../stim.txt .
	ghdl -a $F "$X/xing_pkg.vhd" "$X/sdram_vis.vhd" "$X/sdr_chip.vhd" "$X/port_tb.vhd"; ghdl -e $F port_tb
	./port_tb --ieee-asserts=disable 2>/dev/null | grep -E '^[01]{3} ' > ../g.out)
first() { awk '$1=="011" && strtonum("0x"$3)>=2 {print NR; exit}' "$1"; }
cut1=$(first v.out); cut2=$(first g.out)
tail -n +"$cut1" v.out | tr 'A-FUX' 'a-f00' > v.cmp; tail -n +"$cut2" g.out | tr 'A-FUX' 'a-f00' > g.cmp
n=$(wc -l < v.cmp); m=$(wc -l < g.cmp); [ "$m" -lt "$n" ] && n=$m
if cmp -s <(head -n "$n" v.cmp) <(head -n "$n" g.cmp); then echo "PORT: identical over $n clk_mem"
else echo "PORT: DIFFERS"; exit 1; fi

# 2. core side: GHDL needs "others" in two-bit cases (bench-only edit); probes copy internal signals out
python3 "$X/probe.py" rtl
R=$S/rtl
build() {
	rm -rf ghdlx; mkdir ghdlx; cd ghdlx
	ghdl -a $F "$X/xing_pkg.vhd" "$X/xing_probe.vhd" "$X/bram_beh.vhd" \
	 $R/65C816/P65816_pkg.vhd $R/65C816/AddrGen.vhd $R/65C816/BCDAdder.vhd $R/65C816/AddSubBCD.vhd \
	 $R/65C816/ALU.vhd $R/65C816/MCode.vhd $R/65C816/P65C816.vhd $R/CPU.vhd $R/SWRAM.vhd $R/CEGen.vhd \
	 $R/chip/SA1/SA1DIV.vhd $R/chip/SA1/SA1.vhd $R/chip/SA1/SA1Map.vhd \
	 $R/chip/GSU/GSU_PKG.vhd $R/chip/GSU/GSU.vhd $R/chip/GSU/GSUMap.vhd \
	 $R/chip/DSP/DSPn.vhd $R/chip/DSP/OBC1.vhd $R/chip/SRTC.vhd $R/chip/DSP/DSP_LHRomMap.vhd \
	 $R/chip/CX4/CX4.vhd $R/chip/CX4/CX4Map.vhd \
	 "$X/sdram_vis.vhd" "$X/sdr_chip.vhd" "$X/xing_tb.vhd" "$X/cx4_tb.vhd" && ghdl -e $F xing_tb && ghdl -e $F cx4_tb
	local rc=$?; cd ..; return $rc
}
for k in $(seq 1 20); do
	if build > build.log 2>&1; then break; fi
	grep -q "missing choice" build.log || { cat build.log; exit 1; }
	python3 "$X/fix_cases.py" < build.log
done
for r in "sa1 0" "dlh 0" "gsu 0" "gsu 1"; do set -- $r; python3 "$X/mkrom.py" $1 $2 rom_$1$2.hex; done

run() { (cd ghdlx; ./xing_tb "$@" -gSIM_US=2000 --ieee-asserts=disable 2>&1 | grep -E '^(RUN|spacing|paired|latch|stale|chip|trace)'); echo; }
for e in "0 0" "1 0" "2 0" "0 4"; do set -- $e; run -gMAPPER=1 -gROM_FILE=../rom_sa10.hex -gEXTRA0=$1 -gEXTRA1=$2; done
for t in 0 1; do for e in 0 2; do run -gMAPPER=3 "-gTURBO='$t'" -gROM_FILE=../rom_dlh0.hex -gEXTRA0=$e; done; done
for c in 0 1; do for g in 0 1; do for e in 0 2; do
	run -gMAPPER=2 "-gGSU_TURBO='$g'" -gROM_FILE=../rom_gsu$c.hex -gEXTRA0=$e | sed "s/^RUN/RUN cls=$c/"
done; done; done

for e in 0 1 2; do
	(cd ghdlx; ./cx4_tb -gROM_FILE=../rom_sa10.hex -gEXTRA0=$e --ieee-asserts=disable 2>&1 | grep '^cx4' | sed "s/^/extra0=$e /")
done > cx4.out
cat cx4.out
# WS1 3 is the reset value and must survive one late clk_mem; below 3 the DE10 text reads early too
[ "$(grep -c '^extra0=[01] cx4 dma WS1=[3-7] wrong 0 of' cx4.out)" = 10 ] && [ "$(grep -c 'mirrors: wrong reads 0$' cx4.out)" = 3 ] &&
	echo "PASS cx4" || { echo "FAIL cx4"; exit 1; }
