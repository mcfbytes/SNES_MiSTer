#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# SDRAM refresh and command timing through a cart download, the whole WRAM clear and the reset after it (upstream
# 3ac236a), for the DE25 build and the DE10 text: SNES.sv's own text on rtl/sdram.sv and T04's model. Limits: tRCD,
# tRP, tRC, tRFC, tRRD 0 violations, a REFRESH every 7.8 us in the download, no row older than 64 ms. tRAS rests on
# the chip's auto-precharge lockout, as in snes_sdram.sh. GAP 4 loses words (3ac236a's held write meets the next
# one), so the build's MISTER_OCRAM_FIO_GAP must stay 5 or more.
# usage: tb/de25/snes_refresh.sh   env: DE25_TB_OUT (default tb/out/de25)
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/snes_refresh
command -v iverilog >/dev/null 2>&1 || { echo "tb/de25/snes_refresh.sh: needs iverilog" >&2; exit 2; }
rm -rf "$O"; mkdir -p "$O"
x() {  # NAME START END: that span of SNES.sv, preprocessed as build $d
	XS="$2" XE="$3" awk 'BEGIN {s = ENVIRON["XS"]; e = ENVIRON["XE"]} !on && $0 ~ s {on = 1} on {print} on && $0 ~ e {exit}' \
		"$O/$d/SNES.pp" > "$O/$d/rf_$1.vh"
	tail -1 "$O/$d/rf_$1.vh" | grep -Eq "$3" || { echo "FAIL snes_refresh: no $1 in SNES.sv ($d)"; exit 1; }
}
for d in de10 de25; do
	mkdir -p "$O/$d"
	D=""; [ $d = de25 ] && D=-DMISTER_DE25
	# the ports and build_id.v are not needed: their includes are dropped
	sed '/^`include\|^[ \t]*`include/d' SNES.sv > "$O/$d/SNES.src"
	# shellcheck disable=SC2086
	iverilog -E $D -DSYS_LW_CAPS='""' -o "$O/$d/SNES.pp" "$O/$d/SNES.src"
	x cdl '^wire cart_download = ' '^wire cart_download = '
	x dl  '^wire code_index = &ioctl_index;' '^wire ssbin_download ='
	x rst '^reg RESET_REFRESH = 0;' '^end$'
	x mem '^reg \[17:0\] mem_fill_addr;' '^assign SDRAM_SNI_Q = sdr_sni_dout\[7:0\];'
	sed -i '/^wire cart_download = /d' "$O/$d/rf_dl.vh"
	sed -i 's/^wire cart_download = /assign cart_download = /' "$O/$d/rf_cdl.vh"
	sed -i "s/^\treg \[1:0\] div;/\treg [1:0] div = 2'd0;/" "$O/$d/rf_rst.vh"   # powers up 0 on the FPGA
	# rtl/sdram.sv in the form Icarus takes (tb/de25/snes_sdram.sh's rewrite)
	# shellcheck disable=SC2086
	iverilog -E $D -o "$O/$d/sdram.p0" rtl/sdram.sv
	sed -e "s/\([a-z_]*\) <= '{2{0}};/begin \1[0] <= 0; \1[1] <= 0; end/" -e 's/\<state\[\([0-4]\)\]/state\1/g' \
		-e 's/^\tstate_t state\[5\];/\tstate_t state0, state1, state2, state3, state4;/' \
		-e '/^\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;/d' \
		-e '/^\twire       out_read  = state4.RD;/d' -e '/^\twire       out_sni   = state4.SNI;/d' \
		-e 's/^\treg sni_rd_pending_, sni_wr_pending_;/\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;\n\twire out_read = state4.RD, out_sni = state4.SNI;\n&/' \
		"$O/$d/sdram.p0" > "$O/$d/sdram.sv"
	[ $d = de25 ] || sed -i -e 's/inout  reg \[15:0\] SDRAM_DQ,/inout [15:0] SDRAM_DQ,/' -e 's/SDRAM_DQ <= /dq_r <= /' \
		-e 's/output            SDRAM_nCS,/output reg        SDRAM_nCS,/' \
		-e 's/^\tlocalparam RASCAS_DELAY /\treg [15:0] dq_r; assign SDRAM_DQ = dq_r;\n\tlocalparam RASCAS_DELAY /' "$O/$d/sdram.sv"
	for a in "gap4 4 0" "gap5 5 0" "gap6 6 0" "mut 6 1"; do
		set -- $a
		# shellcheck disable=SC2086
		iverilog -g2012 $D -Psnes_refresh_tb.GAP=$2 -Psnes_refresh_tb.MUT=$3 -I "$O/$d" -s snes_refresh_tb -o "$O/$d/$1.vvp" \
			tb/de25/snes_refresh_tb.sv tb/de25/snes_sdram_model.sv "$O/$d/sdram.sv" sys/de25/de25_sdram_clk.sv \
			> "$O/$d/$1.err" 2>&1 || { echo "FAIL snes_refresh: $d $1 does not compile"; grep -i error "$O/$d/$1.err" | head; exit 1; }
	done
done
for a in gap4 gap5 gap6 mut; do
	for d in de10 de25; do vvp -n "$O/$d/$a.vvp" > "$O/$d/$a.log" 2>&1 < /dev/null & done
	wait
done
fails=0
gap=$(sed -n 's/.*MISTER_OCRAM_FIO_GAP=\([0-9]*\)".*/\1/p' SNES_DE25.qsf)
if [ "${gap:-4}" -ge 5 ]; then echo "ok   SNES_DE25.qsf: MISTER_OCRAM_FIO_GAP=$gap"; else echo "FAIL the build's gap is ${gap:-4}"; fails=1; fi
for d in de10 de25; do
	for a in gap5 gap6; do
		if grep -q '^PASS$' "$O/$d/$a.log"; then echo "ok   $d $a"; else echo "FAIL $d $a"; fails=$((fails + 1)); fi
		grep -v '^PASS$\|^FAIL$\|finish' "$O/$d/$a.log" | sed 's/^/     /'
	done
	echo "note $d gap4: $(grep '^download words' "$O/$d/gap4.log")"
	if grep -q '^FAIL$' "$O/$d/mut.log"; then echo "ok   $d mut: no refresh in the download is caught"
	else echo "FAIL $d mut: not caught"; fails=$((fails + 1)); fi
done
[ $fails -eq 0 ] && echo "PASS tb/de25/snes_refresh.sh" || { echo "FAIL tb/de25/snes_refresh.sh ($fails)"; exit 1; }
