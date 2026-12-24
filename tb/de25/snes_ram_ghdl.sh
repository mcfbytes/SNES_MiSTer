#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# GHDL analyses the DE10 VHDL set (files.qip) and the DE25 one (de25/files_de25.qip), then shows by netlist that the
# DE10 VHDL edits of the DE25 port (defaulted ports for the CX4 data RAM's 2x clock) change no DE10 logic.
# usage: tb/de25/snes_ram_ghdl.sh ALTERA_MF_COMPONENTS_VHD LPM_PACK_VHD [BASE]   (Intel's files, passed by path)
set -eu
cd "$(dirname "$0")/../.."
amf=${1:?usage: tb/de25/snes_ram_ghdl.sh ALTERA_MF_COMPONENTS_VHD LPM_PACK_VHD [BASE]}
lpm=${2:?usage: tb/de25/snes_ram_ghdl.sh ALTERA_MF_COMPONENTS_VHD LPM_PACK_VHD [BASE]}
base=${3:-03fd652}
export PATH="/mnt/source/tools/oss-cad-suite/bin:$PATH"
out=$(mktemp -d "${TMPDIR:-/tmp}/snes_ghdl.XXXXXX"); trap 'rm -rf "$out"' EXIT
G="--std=08 -fsynopsys -frelaxed -Wno-binding -Wno-hide -Wno-shared -Wno-library"

# the VHDL files a qip lists (sub-qips followed), paths from the repository root
qip_vhdl() {
	python3 -I - "$1" <<'PYEOF'
import os, re, sys
def walk(q):
    d = os.path.dirname(q)
    for line in open(q):
        m = re.search(r'-name (VHDL_FILE|QIP_FILE)\s+(?:\[file join \$::quartus\(qip_path\)\s+(\S+)\s*\]|(\S+))', line)
        if not m:
            continue
        p = os.path.normpath(os.path.join(d, m.group(2) or m.group(3)))
        if m.group(1) == 'QIP_FILE':
            walk(p)
        else:
            print(p)
walk(sys.argv[1])
PYEOF
}

# rtl/bram.vhd instantiates `work.X` with no `entity` and before X is declared (Quartus takes it, GHDL does not):
# its design units are analysed as separate files with `entity` added. Prints the list to analyse.
units() {
	for f in "$@"; do
		case $f in
		*rtl/bram.vhd)
			python3 -I - "$f" "$w/bram" <<'PYEOF'
import os, re, sys
src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
text = re.sub(r':\s*work\.', ': entity work.', open(src).read())
for k, u in enumerate(re.split(r'(?im)^(?=LIBRARY ieee;)', text)):
    if re.search(r'(?i)^\s*(entity|architecture)\b', u, re.M):
        p = os.path.join(dst, 'u%02d.vhd' % k); open(p, 'w').write(u); print(p)
PYEOF
			;;
		*) echo "$f";;
		esac
	done
}

# analyse in dependency order: packages first, then until no file is left or none more goes through
analyse() {
	w=$1; shift
	mkdir -p "$w"
	# shellcheck disable=SC2046
	set -- $(units "$@")
	# shellcheck disable=SC2086
	ghdl -a $G --work=altera_mf --workdir="$w" "$amf" && ghdl -a $G --work=lpm --workdir="$w" "$lpm"
	left=$(for f in "$@"; do case $f in *[Pp][Kk][Gg]*) echo "$f";; esac; done; for f in "$@"; do case $f in *[Pp][Kk][Gg]*) ;; *) echo "$f";; esac; done)
	while [ -n "$left" ]; do
		next=; done_one=0
		for f in $left; do
			# shellcheck disable=SC2086
			if ghdl -a $G --workdir="$w" -P"$w" "$f" 2>"$w/err"; then done_one=1; else next="$next $f"; fi
		done
		left=$next
		[ $done_one = 1 ] || break
	done
	# rtl/CPU.vhd's case at :569 has no `when others` (GHDL refuses, Quartus takes it; T11), SNES.vhd needs it
	bad=$(for f in $left; do case $f in rtl/CPU.vhd|rtl/SNES.vhd) ;; *) echo "$f";; esac; done)
	if [ -n "$bad" ]; then
		echo "FAIL analysis: $bad"; for f in $bad; do ghdl -a $G --workdir="$w" -P"$w" "$f" 2>&1 | head -5; done; return 1
	fi
	echo "analysed $(( $# - $(echo $left | wc -w) )) of $# files${left:+; not analysed:$left (CPU.vhd:569 lacks when others)}"
}

de10=$(qip_vhdl files.qip)
de25=$(qip_vhdl de25/files_de25.qip)
echo "DE10 set (files.qip):"; analyse "$out/de10" $de10
echo "DE25 set (de25/files_de25.qip):"; analyse "$out/de25" $de25

# DE10 netlists at BASE and now, of CX4 and of dpram_difclk at GSU CACHE's shape: only CLK2X/clock2x lines may differ.
# GHDL synthesises neither GSU.vhd (:1044) nor CX4Map.vhd (:137): CX4Map's diff is checked as text.
mkdir -p "$out/base"
for f in $de10; do mkdir -p "$out/base/${f%/*}"; git show "$base:$f" > "$out/base/$f"; done
(cd "$out/base" && analyse "$out/base/w" $de10) | sed "s/^/  base: /"
rc=0
for top in CX4 "-gaddr_width_a=9 -gaddr_width_b=9 dpram_difclk"; do
	# shellcheck disable=SC2086
	ghdl --synth $G --workdir="$out/base/w" -P"$out/base/w" --out=verilog $top 2>/dev/null | grep -v '^ *//\|/\*#' > "$out/n.base.v" || true
	# shellcheck disable=SC2086
	ghdl --synth $G --workdir="$out/de10" -P"$out/de10" --out=verilog $top 2>/dev/null | grep -v '^ *//\|/\*#' > "$out/n.now.v" || true
	[ -s "$out/n.base.v" ] && [ -s "$out/n.now.v" ] || { echo "FAIL no netlist for $top"; rc=1; continue; }
	d=$(diff "$out/n.base.v" "$out/n.now.v" | grep '^[<>]' || true)
	extra=$(printf '%s\n' "$d" | grep -iv '^> *input  *\(clk2x\|clock2x\),$\|^> *\.\(clk2x\|clock2x\)(clk2x),\?$' | grep -v '^$' || true)
	echo "$top: netlist diff: $(printf '%s\n' "$d" | grep -c '^[<>]') line(s)"; printf '%s\n' "$d" | sed 's/^/  /'
	[ -z "$extra" ] || { echo "FAIL $top: the DE10 netlist changed beyond the CLK2X input"; rc=1; }
done
d=$(git diff "$base" -- rtl/chip/CX4/CX4Map.vhd | grep '^[-+][^-+]' || true)
echo "CX4Map.vhd: text diff"; printf '%s\n' "$d" | sed 's/^/  /'
# 074a442 wrote ROM_ADDR at equal widths, the same bits
extra=$(printf '%s\n' "$d" | grep -v "^+	*CLK2X	*: in std_logic := '0';\|^+	*CLK2X	*=> CLK2X,$" |
	grep -vF -e "-	ROM_ADDR <= CART_ADDR and ROM_MASK(22 downto 0);" \
		-e "+	ROM_ADDR <= '0' & (CART_ADDR and ROM_MASK(21 downto 0));" | grep -v '^$' || true)
[ -z "$extra" ] || { echo "FAIL CX4Map.vhd changed beyond the CLK2X port and its pass-through"; rc=1; }
[ $rc = 0 ] && echo "PASS DE10 and DE25 sets analysed; DE10 netlists differ by the CLK2X input only"
exit $rc
