#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# de25/SPEC.md T12's download bench: tb/fio_tb.sv under FIO_TB_SNES, WIDE 1, clk_sys 21.477 MHz (23280 ps half
# period), GAP 4 and 6, each plain and with LW_TB_CDC, under each seed. Its core is SNES.sv's download path as the
# DE25 build reads it (extracted here, preprocessed with MISTER_DE25), rtl/sdram.sv's DE25 form and T04's chip model.
# usage: tb/de25/snes_fio.sh
# env:   DE25_TB_OUT (tb/out/de25); FIO_TB_SEEDS ("1 2"); FIO_TB_IMAGE, an image with Icarus 12 for the runs (default
#        de25-tb-iv:local; empty: the iverilog on PATH, which must take sys/hps_io.sv). -E runs on the host's iverilog.
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/snes_fio
IMG=${FIO_TB_IMAGE-de25-tb-iv:local}
SEEDS=${FIO_TB_SEEDS:-1 2}
OCRF="sys/ocram_xing.sv sys/ocram_ring_rd.sv sys/ocram_bind.sv sys/ocram_mnt_wr.sv sys/ocram_osd_wr.sv sys/ocram_blk_req.sv"
FIF="tb/fio_tb.sv tb/golden/gold_lw_lane.sv sys/lw_lane.sv sys/hps_ocram_rx.sv $OCRF sys/lw_cdc.sv sys/hps_io.sv"
FID="-DMISTER_LW -DMISTER_LW_LANE -DMISTER_OCRAM -DMISTER_OCRAM_OSD -DFIO_TB_SNES -DFIO_TB_WIDE=1 -DFIO_TB_SYS_HP_PS=23280"

# compile and run every shape (in the container, or here)
inner() {
	for g in 4 6; do
		for m in plain cdc; do
			d=""; [ "$m" = cdc ] && d=-DLW_TB_CDC
			# shellcheck disable=SC2086
			iverilog -g2012 $FID -DFIO_TB_GAP=$g $d -I sys -I "$O" -s fio_tb -o "$O/g${g}_$m.vvp" $FIF \
				tb/de25/snes_fio_core.sv tb/de25/snes_sdram_model.sv "$O/sdram.sv" sys/de25/de25_sdram_clk.sv \
				> "$O/g${g}_$m.err" 2>&1 || true
			[ -f "$O/g${g}_$m.vvp" ] || { echo "FAIL snes_fio: g$g $m does not compile"; grep -i error "$O/g${g}_$m.err" | head; exit 1; }
		done
	done
	for v in "$O"/*.vvp; do
		for s in $SEEDS; do vvp -n "$v" +lw_seed="$s" > "${v%.vvp}.$s.log" 2>&1 < /dev/null & done
	done
	wait
}
if [ -n "${FIO_TB_INNER:-}" ]; then inner; exit 0; fi

command -v iverilog >/dev/null 2>&1 || { echo "tb/de25/snes_fio.sh: needs iverilog on PATH (for -E)" >&2; exit 2; }
mkdir -p "$O"
rm -f "$O"/*.vvp "$O"/*.log "$O"/*.err

# SNES.sv's download decode, its RESET_N block, and from mem_fill_addr to the end of the sdram instance
x() {  # NAME START-LINE-REGEX END-LINE-REGEX
	XS="$2" XE="$3" awk 'BEGIN {s = ENVIRON["XS"]; e = ENVIRON["XE"]} !on && $0 ~ s {on = 1} on {print} on && $0 ~ e {exit}' \
		SNES.sv > "$O/$1.raw"
	[ -s "$O/$1.raw" ] && tail -1 "$O/$1.raw" | grep -Eq "$3" || { echo "FAIL snes_fio: no $1 in SNES.sv"; exit 1; }
}
x cdl '^wire cart_download = ' '^wire cart_download = '   # the first: the DE25 one, above hps_io
x dl  '^wire code_index = &ioctl_index;' '^wire ssbin_download ='
x rst '^reg RESET_REFRESH = 0;' '^end$'
x mem '^reg \[17:0\] mem_fill_addr;' '^assign SDRAM_SNI_Q = sdr_sni_dout\[7:0\];'
# div powers up 0 on the FPGA; in simulation it would stay X (bench copy only)
sed -i "s/^\treg \[1:0\] div;\$/\treg [1:0] div = 2'd0;/" "$O/rst.raw"
grep -q "reg \[1:0\] div = 2'd0;" "$O/rst.raw" || { echo "FAIL snes_fio: RESET_N's div not found"; exit 1; }
grep -q 'sdram_init_sr' "$O/mem.raw" && grep -q '^sdram sdram' "$O/mem.raw" && grep -q 'dl_idle_rfs' "$O/mem.raw" ||
	{ echo "FAIL snes_fio: SNES.sv's download path is not as expected"; exit 1; }
for f in cdl dl rst mem; do iverilog -E -DMISTER_DE25 -o "$O/snes_fio_$f.vh" "$O/$f.raw"; done

# rtl/sdram.sv's DE25 form as Icarus takes it (tb/de25/snes_sdram.sh's rewrite, copies only)
iverilog -E -DMISTER_DE25 -o "$O/sdram.p0" rtl/sdram.sv
sed -e "s/\([a-z_]*\) <= '{2{0}};/begin \1[0] <= 0; \1[1] <= 0; end/" -e 's/\<state\[\([0-4]\)\]/state\1/g' \
	-e 's/^\tstate_t state\[5\];/\tstate_t state0, state1, state2, state3, state4;/' \
	-e '/^\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;/d' \
	-e '/^\twire       out_read  = state4.RD;/d' -e '/^\twire       out_sni   = state4.SNI;/d' \
	-e 's/^\treg sni_rd_pending_, sni_wr_pending_;/\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;\n\twire out_read = state4.RD, out_sni = state4.SNI;\n&/' \
	"$O/sdram.p0" > "$O/sdram.sv"
! grep -q "'{2{\|state\[" "$O/sdram.sv" && grep -q 'state_t state0,' "$O/sdram.sv" && grep -q 'reg old_rd0,' "$O/sdram.sv" ||
	{ echo "FAIL snes_fio: the Icarus form of rtl/sdram.sv is not as expected"; exit 1; }

if [ -n "$IMG" ]; then
	docker run --rm -u "$(id -u):$(id -g)" -e FIO_TB_INNER=1 -e DE25_TB_OUT="${DE25_TB_OUT:-tb/out/de25}" \
		-e FIO_TB_SEEDS="$SEEDS" -v "$PWD:/w" -w /w "$IMG" sh tb/de25/snes_fio.sh
else inner; fi

fails=0
for l in "$O"/*.log; do
	r=$(grep -E '^(PASSED|FAILED)' "$l" | tail -1 || true)
	case "$r" in
		PASSED*) echo "ok   $(basename "$l" .log): $r";;
		*) echo "FAIL $(basename "$l" .log): ${r:-no result}"; grep '^FAIL' "$l" | head -5 || true; fails=$((fails + 1));;
	esac
	grep -E '^   (REFRESH|download path):|^model mailbox: violations' "$l" | sed 's/^/     /' || true
done
[ "$fails" -eq 0 ] && echo "PASS tb/de25/snes_fio.sh" || { echo "FAIL tb/de25/snes_fio.sh ($fails)"; exit 1; }
