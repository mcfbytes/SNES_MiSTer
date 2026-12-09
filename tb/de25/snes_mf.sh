#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Benches de25/rtl/snes_mf_a5.{sv,vhd} against Intel's models of the megafunctions they replace (snes_mf_tb.sv).
# usage: tb/de25/snes_mf.sh ALTERA_MF_V MODEL220_V [DE10_DB_DIR]   (env: SNES_MF_N vectors per case, default 1000000)
#   ALTERA_MF_V, MODEL220_V  Intel's altera_mf.v and 220model.v (Quartus simulation libraries; not in this repository)
#   DE10_DB_DIR              a DE10 Quartus 17 build's db/: its scfifo and lpm_divide netlists are translated
#                            (ahdl2v.py) and compared too: q while empty, division by zero (the models give no answer)
# Needs iverilog, yosys with the ghdl plugin (the VHDL entities become Verilog for iverilog), Verilator with DE10_DB_DIR.
set -eu
cd "$(dirname "$0")/../.."
mf=${1:?usage: tb/de25/snes_mf.sh ALTERA_MF_V MODEL220_V [DE10_DB_DIR]}
m220=${2:?usage: tb/de25/snes_mf.sh ALTERA_MF_V MODEL220_V [DE10_DB_DIR]}
db=${3:-}
n=${SNES_MF_N:-1000000}
yosys=${YOSYS:-yosys}
out=$(mktemp -d "${TMPDIR:-/tmp}/snes_mf.XXXXXX"); trap 'rm -rf "$out"' EXIT
for e in SA1MULT SPC7110_UMULT SPC7110_SMULT SPC7110_UDIV SPC7110_SDIV SPC7110_FIFO; do
	(cd "$out" && "$yosys" -q -m ghdl -p "ghdl --std=08 -Wno-binding $OLDPWD/de25/rtl/snes_mf_a5.vhd -e $e; write_verilog -noattr vhdl_$e.v")
done
def=""
net=""
cases="mult div scfifo dcfifo"
if [ -n "$db" ]; then
	python3 tb/de25/ahdl2v.py "$out/netf.v" "$db"/scfifo_ui91.tdf "$db"/a_dpfifo_ha91.tdf "$db"/cmpr_4l8.tdf
	python3 tb/de25/ahdl2v.py "$out/netd.v" "$db"/lpm_divide_dbr.tdf "$db"/lpm_divide_jpr.tdf "$db"/sign_div_unsign_pqh.tdf \
		"$db"/sign_div_unsign_v8i.tdf "$db"/alt_u_div_gkf.tdf "$db"/alt_u_div_ucg.tdf
	def="-DNETLIST"
	net="$out/netf.v"
	verilator --binary --timing -j 8 -Wno-fatal -Wno-lint -Wno-style -Wno-UNOPTFLAT --Mdir "$out/vl" --top-module snes_mf_net_tb \
		-o divnet tb/de25/snes_mf_net_tb.sv de25/rtl/snes_mf_a5.sv "$out/netd.v" > "$out/vl.log" 2>&1 || { tail "$out/vl.log"; exit 1; }
	cases="$cases divnet"
fi
iverilog -g2012 $def -o "$out/tb.vvp" -s snes_mf_tb tb/de25/snes_mf_tb.sv de25/rtl/snes_mf_a5.sv "$out"/vhdl_*.v $net "$mf" "$m220" \
	2>&1 | grep -v 'sorry: constant selects\|coerced to inout\|warning: Some modules have no timescale\|inherit timescale\|: Module .* declared here' || true
for c in $cases; do
	if [ $c = divnet ]; then "$out/vl/divnet" +n=$n > "$out/$c.log" 2>&1 &
	else vvp -n "$out/tb.vvp" +case=$c +n=$n > "$out/$c.log" 2>&1 & fi
done
wait
fail=0
for c in $cases; do
	grep -v '^VCD\|^\*\*\|^- \|finish called' "$out/$c.log" | tail -${SNES_MF_TAIL:-4}
	grep -q "^PASS $c" "$out/$c.log" || fail=1
done
[ $fail = 0 ] && echo "snes_mf: PASS" || { echo "snes_mf: FAIL"; exit 1; }
