#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Savestates and MSU-1 data through ddr_axi4 (tb/de25/snes_ddram_tb.sv), the port stopping now and then as it does when
# the scaler and Linux hold the memory: de25/rtl/ddram_a5.sv must give no wrong byte; the DE10's rtl/ddram.sv must
# fail in saves, loads and MSU data (its limits are printed); planted faults must be caught.
# usage: tb/de25/snes_ddram.sh   env: DE25_TB_OUT (default tb/out/de25)
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/snes_ddram
command -v verilator >/dev/null 2>&1 || { echo "tb/de25/snes_ddram.sh: needs Verilator" >&2; exit 2; }
mkdir -p "$O"; O=$(cd "$O" && pwd)
build() { # NAME DDRAM_FILE DEFINES...
	n=$1 f=$2; shift 2
	verilator --binary --timing -DMISTER_DE25 -DMISTER_LW "$@" --x-initial 0 --x-assign 0 -Wno-fatal -Wno-lint -Wno-style -Wno-MULTIDRIVEN \
		-Wno-TIMESCALEMOD --timescale 1ps/1ps --top-module snes_ddram_tb --Mdir "$O/$n" -o sim tb/de25/snes_ddram_tb.sv \
		rtl/savestates.sv rtl/savestates_regs.sv rtl/savestates_map.sv rtl/savestates_sa1.sv rtl/chip/MSU1/MSU.sv \
		rtl/chip/MSU1/msu_data_store.sv sys/lw_cdc.sv sys/de25/ddr_axi4.sv de25/rtl/snes_ram_a5.sv "$f" > "$O/$n.build" 2>&1 ||
		{ grep -A3 '%Error' "$O/$n.build" | head -n 20; return 1; }
}
sim() { n=$1; shift; "$O/$n/sim" "$@" > "$O/$n.log" 2>&1 || :; grep -q '^PASS' "$O/$n.log"; }
say() { grep -m1 '^stops\|^FAIL' "$O/$1.log" || echo "no result"; }
S=de25/rtl/ddram_a5.sv; fails=0; nf=0
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
grep -q 'rtl/ddram_a5.sv \]' de25/files_de25.qip && ! grep -q '\.\./rtl/ddram.sv' de25/files_de25.qip || bad "files_de25.qip does not list ddram_a5.sv alone"
build good $S || { echo "FAILED: snes_ddram does not build"; exit 1; }
# the last: plain latency only, where the MSU data steps over 0x2200_0000 (one word's wait there, as on the DE10)
for a in "+long=0" "+long=3400" "+long=28500 +seed=1" "+long=28500 +seed=2" "+long=28500 +per=60000" "+long=45000 +per=140000" \
	"+long=0 +lat=1800" "+long=0 +cross=1"; do
	# shellcheck disable=SC2086
	if sim good $a; then echo "ok   $a: $(say good)"; else bad "$a: $(say good)"; fi
done
build de10 rtl/ddram.sv -DDE10_DDRAM || { echo "FAILED: the DE10's ddram.sv does not build"; exit 1; }
if sim de10 +long=0; then echo "ok   the DE10's text without stops: $(say de10)"; else bad "the DE10's text without stops: $(say de10)"; fi
for l in 1800 2500 3400 5000 10000 15000 20000; do sim de10 +long=$l || :; echo "note the DE10's text: $(say de10)"; done
if sim de10 +long=28500; then bad "the DE10's text passes with stops of 28.5 us"
elif grep -q 'save [1-9].*load [1-9].*MSU [1-9]' "$O/de10.log"; then echo "ok   the DE10's text fails in all three: $(say de10)"
else bad "the DE10's text does not fail in all three: $(say de10)"; fi
while IFS='|' read -r name expr; do
	nf=$((nf + 1)); sed "$expr" $S > "$O/f_$name.sv"
	! cmp -s $S "$O/f_$name.sv" || { bad "fault $name: the edit matched nothing"; continue; }
	build "f_$name" "$O/f_$name.sv" || { bad "fault $name: does not build"; continue; }
	if sim "f_$name" +long=28500; then bad "fault $name: not caught"; else echo "ok   fault $name: caught ($(say "f_$name"))"; fi
done <<'F'
no_prime|s/PRIME(1'b1)/PRIME(1'b0)/
no_drop|s/drop <= 1'b1; /drop <= 1'b0; /
no_inval|s/\.inval(q_push)/.inval(1'b0)/;s/act \& (pa == nxt)/act \& (pa == nxt || pa == nxt - 29'd1)/
short_wq|s/w_pend \& ~qn\[4\]/w_pend \& (qn == 5'd0) \& slot/
we_late|s/if (seen != rom_req) begin/if (seen != rom_req \&\& slot) begin/;s/seen <= rom_req;/if (slot) seen <= rom_req;/
F
[ $fails -eq 0 ] && echo "PASSED: snes_ddram, $nf planted faults caught" || { echo "FAILED: snes_ddram ($fails)"; exit 1; }
