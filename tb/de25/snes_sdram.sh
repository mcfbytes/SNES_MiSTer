#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# rtl/sdram.sv's DE25 form against its DE10 text, de25/SPEC.md T04's acceptance (a)-(h); logs in $O.
# (b) compares every pin and output at every clk_mem edge; (e)-(g) compare dout0/dout1 at clk_sys edges.
# usage: tb/de25/snes_sdram.sh [N_B [N_ARMS]]   (defaults 1000000 and 300000; about 6 minutes, 7 runs in parallel)
# env:   DE25_TB_OUT (default tb/out/de25); ALTERA_MF_V, Intel's altera_mf.v (else the bench's altddio_out)
set -eu
cd "$(dirname "$0")/../.."
NB=${1:-1000000}
NA=${2:-300000}
O=${DE25_TB_OUT:-tb/out/de25}/snes_sdram
command -v iverilog >/dev/null 2>&1 || { echo "tb/de25/snes_sdram.sh: needs Icarus Verilog (iverilog, vvp)" >&2; exit 2; }
mkdir -p "$O"

# side NAME MODULE [defines]: rtl/sdram.sv as that build reads it, renamed, in the form Icarus takes (copies only:
# '{2{0}}, state[i] -> statei, declarations moved above first use; DE10 text: SDRAM_DQ register -> dq_r, SDRAM_nCS reg)
side() {
	n=$1 m=$2; shift 2
	iverilog -E "$@" -o "$O/$n.p0" rtl/sdram.sv
	sed -e "s/\([a-z_]*\) <= '{2{0}};/begin \1[0] <= 0; \1[1] <= 0; end/" -e 's/\<state\[\([0-4]\)\]/state\1/g' \
		-e 's/^\tstate_t state\[5\];/\tstate_t state0, state1, state2, state3, state4;/' \
		-e '/^\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;/d' \
		-e '/^\twire       out_read  = state4.RD;/d' -e '/^\twire       out_sni   = state4.SNI;/d' \
		-e 's/^\treg sni_rd_pending_, sni_wr_pending_;/\treg old_rd0, old_rd1, old_wr0, old_wr1, old_sni_rd, old_sni_wr;\n\twire out_read = state4.RD, out_sni = state4.SNI;\n&/' \
		"$O/$n.p0" > "$O/$n.pp"
	! grep -q "'{2{\|state\[" "$O/$n.pp" && grep -q 'state_t state0,' "$O/$n.pp" && grep -q 'reg old_rd0,' "$O/$n.pp" ||
		{ echo "FAIL snes_sdram: the Icarus form of $n is not as expected"; exit 1; }
	if grep -q 'inout  reg \[15:0\] SDRAM_DQ' "$O/$n.pp"; then
		sed -e "s/^module sdram\$/module $m/" -e 's/inout  reg \[15:0\] SDRAM_DQ,/inout [15:0] SDRAM_DQ,/' \
			-e 's/SDRAM_DQ <= /dq_r <= /' -e 's/output            SDRAM_nCS,/output reg        SDRAM_nCS,/' \
			-e 's/^\tlocalparam RASCAS_DELAY /\treg [15:0] dq_r; assign SDRAM_DQ = dq_r;\n\tlocalparam RASCAS_DELAY /' \
			"$O/$n.pp" > "$O/$n.sv"
		[ "$(grep -c 'dq_r <= ' "$O/$n.sv")" -eq 2 ] && grep -q 'assign SDRAM_DQ = dq_r' "$O/$n.sv" &&
			grep -q 'output reg        SDRAM_nCS' "$O/$n.sv" ||
			{ echo "FAIL snes_sdram: the DE10 text's SDRAM_DQ/SDRAM_nCS were not found as expected"; exit 1; }
	else sed -e "s/^module sdram\$/module $m/" "$O/$n.pp" > "$O/$n.sv"; fi
	grep -q "^module $m\$" "$O/$n.sv" || { echo "FAIL snes_sdram: no module sdram in rtl/sdram.sv"; exit 1; }
}
MF=""
[ -n "${ALTERA_MF_V:-}" ] && MF="-DSNES_TB_ALTERA_MF $ALTERA_MF_V"
# build NAME B-SIDE PARAMS...
build() {
	n=$1 b=$2; shift 2
	P=""; for p in "$@"; do P="$P -Psnes_sdram_tb.$p"; done
	# shellcheck disable=SC2086
	iverilog -g2012 $P -s snes_sdram_tb -o "$O/$n.vvp" tb/de25/snes_sdram_tb.sv tb/de25/snes_sdram_model.sv \
		"$O/de10.sv" "$O/$b.sv" sys/de25/de25_sdram_clk.sv $MF 2>&1 | grep -v 'warning\|timescale\|sorry: constant selects' || true
	[ -f "$O/$n.vvp" ] || { echo "FAIL snes_sdram: $n did not compile"; exit 1; }
}
run() { vvp -n "$O/$1.vvp" > "$O/$1.log" 2>&1 < /dev/null || true; }

fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails + 1)); }
modelline() { grep "^model $2: $3" "$O/$1.log" | head -1; }
zero_viol() {  # LOG SIDE: no tRCD, tRP (to an ACTIVE), tRC or tRFC violation in that side's model
	modelline "$1" "$2" violations | grep -q 'tRCD 0 tRP(ACTIVE) 0 tRC 0 tRFC 0 '
}

# (a)
if sh tb/de25/snes_de10_same.sh > "$O/de10_same.log" 2>&1 && grep -q 'rtl/sdram.sv: the base' "$O/de10_same.log"; then
	ok "(a) $(grep 'rtl/sdram.sv' "$O/de10_same.log" | sed 's/^ok *//')"
else bad "(a) snes_de10_same.sh ($O/de10_same.log)"; fi

rm -f "$O"/*.vvp
side de10 sdram_a
side de25 sdram_b -DMISTER_DE25
side late sdram_b -DMISTER_DE25 -DSNES_DE25_CH1_LATE
side sa2  sdram_b -DMISTER_DE25 -DSNES_DE25_SDRAM_SA2
build b    de25 N="$NB" MODE=0 PH=5820
build c    de25 MODE=2
build d    de25 N="$NA" MODE=1 PH=6747 STRICT=0
build dnl  de25 N="$NA" MODE=1 PH=6747 STRICT=0 NOLOCK=1
build e    de25 N="$NA" MODE=1 PH=6747 SB=1 STRICT=0
build f    late N="$NA" MODE=1 PH=6747 LATE=1 STRICT=0
build g    sa2  N="$NA" MODE=1 PH=6747 LATE=1 SA2=1 STRICT=0
for r in b c d dnl e f g; do run $r & done
wait

# (b)
if grep -q '^PASS$' "$O/b.log"; then
	ok "(b) DE25 against DE10, every clk_mem edge: $(grep '^requests' "$O/b.log")"
	ok "    $(grep '^clk_mem edges' "$O/b.log")"
else grep -m3 'DIFF' "$O/b.log" || true; bad "(b) ($O/b.log)"; fi
# (c)
if grep -q '^PASS$' "$O/c.log"; then ok "(c) $(grep '^init: B' "$O/c.log")"; ok "    $(grep '^init: after' "$O/c.log")"
else bad "(c) ($O/c.log)"; fi
# (d)
if grep -q '^PASS$' "$O/d.log" && zero_viol d B && zero_viol d A; then
	ok "(d) SNES-shaped traffic, both texts: $(modelline d B violations | sed 's/^model B: //')"
	ok "    $(modelline d B auto-precharge | sed 's/^model B: //')"
else bad "(d) violations or data ($O/d.log)"; fi
if zero_viol dnl B; then ok "(d) NO_TRAS_LOCKOUT: $(modelline dnl B auto-precharge | sed 's/^model B: //')"
else bad "(d) NO_TRAS_LOCKOUT ($O/dnl.log)"; fi
ok "    commands, DE10 text: $(modelline d A ACT | sed 's/^model A: //')"
echo "note (d) $(modelline d A rd/wr | sed 's/.*REFRESH inside/REFRESH inside/') (DE10 text; DE25 $(modelline d B rd/wr | sed 's/.*precharge //'))"
# (e) (f) (g)
for r in e f g; do
	case $r in e) w="S-B, registered strobes";; f) w="late ch1 (SNES_DE25_CH1_LATE)";; g) w="S-A2 (SNES_DE25_SDRAM_SA2)";; esac
	if grep -q '^PASS$' "$O/$r.log"; then
		ok "($r) $w: $(grep '^clk_mem edges' "$O/$r.log")"
		ok "    $(grep '^data:' "$O/$r.log")"
		ok "    tRRD: $(modelline $r B violations | sed 's/.*tRRD/tRRD/;s/ setup.*//') (DE10 text: $(modelline $r A violations | sed 's/.*tRRD/tRRD/;s/ setup.*//'))"
		[ "$r" = g ] && ok "    $(grep '^S-A2:' "$O/g.log" | tail -1)"
		[ "$r" = e ] && echo "note $(grep '^S-B:' "$O/e.log")"
	else grep -m3 'DIFF\|S-A2' "$O/$r.log" || true; bad "($r) $w ($O/$r.log)"; fi
done
# (h)
for r in d e f g; do
	echo "---- (h) $r: A = DE10 text, B = $(case $r in d) echo DE25;; e) echo S-B;; f) echo late ch1;; g) echo S-A2;; esac)"
	sed -n '/^edges (M1..M12)/,/^PASS\|^FAIL/p' "$O/$r.log" | grep -v '^PASS\|^FAIL'
done
[ "$fails" -eq 0 ] && echo "PASS tb/de25/snes_sdram.sh" || { echo "FAIL tb/de25/snes_sdram.sh ($fails)"; exit 1; }
