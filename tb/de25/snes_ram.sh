#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Benches de25/rtl/snes_ram_a5.* per site shape against Intel's models of rtl/bram.vhd, mlab.vhd and cx4cache.vhd.
# usage: tb/de25/snes_ram.sh ALTERA_MF_V [CASE ...]   (env: SNES_RAM_SCALE=percent of the cycle counts, TMPDIR)
set -eu
cd "$(dirname "$0")/../.."
mf=${1:?usage: tb/de25/snes_ram.sh ALTERA_MF_V [CASE ...]}; shift
export PATH="/mnt/source/tools/oss-cad-suite/bin:$PATH"
out=$(mktemp -d "${TMPDIR:-/tmp}/snes_ram.XXXXXX"); trap 'rm -rf "$out"' EXIT
python3 tb/de25/snes_ram_sites.py . > "$out/sites" || { grep FAIL "$out/sites"; exit 1; }
tail -1 "$out/sites"

# the DE25 entities per site shape, as GHDL netlists; the SV cores stay black boxes, bound by iverilog
ghdl -a --std=08 --workdir="$out" de25/rtl/snes_ram_a5.vhd
while read -r name ent gens; do
	[ -n "$name" ] || continue
	gargs=; for g in $gens; do gargs="$gargs -g$g"; done
	# shellcheck disable=SC2086
	ghdl --synth --std=08 --workdir="$out" --out=verilog $gargs "$ent" 2>/dev/null > "$out/$name.v"
	sed -i "s/^module $ent\$/module dut_$name/" "$out/$name.v"
done <<'EOF'
hoam     spram        addr_width=5 data_width=8
iram     spram        addr_width=11 data_width=8
cx4rom   spram        addr_width=10 data_width=24 mem_init_file=rtl/chip/CX4/drom.mif
dspprog  spram_sz     addr_width=13 data_width=24 numwords=8096 mem_init_file=rtl/chip/DSP/dsp11b23410_p.mif
dspdata  spram_sz     addr_width=13 data_width=16 numwords=7168 mem_init_file=rtl/chip/DSP/dsp11b23410_d.mif
vram     dpram        addr_width=15 data_width=8
cgram    dpram        addr_width=8 data_width=15
sprbuf   dpram        addr_width=8 data_width=9
regram   dpram        addr_width=7 data_width=8
brr      dpram        addr_width=7 data_width=16
dspnram  dpram        addr_width=11 data_width=8
uart     dpram        addr_width=9 data_width=8
aram     dpram_dif    addr_width_a=16 data_width_a=8 addr_width_b=15 data_width_b=16
bsram    dpram_dif    addr_width_a=18 data_width_a=8 addr_width_b=17 data_width_b=16
oam      dpram_dif    addr_width_a=8 data_width_a=16 addr_width_b=7 data_width_b=32
chdata   dpram        addr_width=10 data_width=8 mem_init_file=rtl/chip/BSX/bsx121-124.mif
rangetbl mlab         addr_width=5 data_width=7
cx4cache cx4cache
gsucache dpram_difclk addr_width_a=9 data_width_a=8 addr_width_b=9 data_width_b=8
cx4ram   dpram_difclk addr_width_a=12 data_width_a=8 addr_width_b=12 data_width_b=8
EOF

# one copy of each GHDL submodule; an init-file RAM gets the .mif's words (what Quartus's ram_init_file loads)
python3 -I - "$out" <<'PYEOF'
import glob, os, re, sys
out = sys.argv[1]
seen, parts = set(), []
def mif2hex(path, dst, size):
    words, depth, width, radix = {}, 0, 0, 'HEX'
    body = False
    for line in open(path):
        line = line.split('--')[0].strip().rstrip(';').strip()
        if not line:
            continue
        u = line.upper()
        if not body:
            if u.startswith('DEPTH'): depth = int(u.split('=')[1])
            elif u.startswith('WIDTH'): width = int(u.split('=')[1])
            elif u.startswith('DATA_RADIX'): radix = u.split('=')[1].strip()
            elif u == 'CONTENT BEGIN': body = True
            continue
        if u == 'END':
            break
        a, v = [x.strip() for x in line.split(':', 1)]
        base = 16 if radix == 'HEX' else (2 if radix == 'BIN' else 10)
        vals = [int(x, base) for x in v.split()]
        if a.startswith('['):
            lo, hi = [int(x, 16) for x in a.strip('[]').split('..')]
            for k in range(lo, hi + 1): words[k] = vals[(k - lo) % len(vals)]
        else:
            for k, x in enumerate(vals): words[int(a, 16) + k] = x
    with open(dst, 'w') as f:
        for k in range(max(depth, size)): f.write('%x\n' % words.get(k, 0))
for fn in sorted(glob.glob(os.path.join(out, '*.v'))):
    text = open(fn).read()
    for m in re.finditer(r'^module (\S+)\n.*?^endmodule\n', text, re.S | re.M):
        mod = m.group(0)
        if m.group(1) in seen:
            continue
        seen.add(m.group(1))
        mi = re.search(r'\(\* ram_init_file="([^"]+)" \*\) reg \[[^\]]+\] (\w+)\[(\d+):0\] ;', mod)
        if mi:
            hexf = os.path.join(out, re.sub(r'\W', '_', mi.group(1)) + '.hex')
            mif2hex(os.path.join(os.getcwd(), mi.group(1)), hexf, int(mi.group(3)) + 1)
            mod = mod.replace(mi.group(0), mi.group(0) + '\n  initial $readmemh("%s", %s);' % (hexf, mi.group(2)))
        parts.append(mod)
open(os.path.join(out, 'duts.v'), 'w').write('\n'.join(parts))
PYEOF

iverilog -g2012 -DSNES_A5_RDW_X -o "$out/tb.vvp" -s snes_ram_tb tb/de25/snes_ram_tb.sv de25/rtl/snes_ram_a5.sv "$out/duts.v" "$mf" \
	2>&1 | grep -v 'coerced to inout\|sorry: constant selects\|warning: Some modules have no timescale\|: inherits timescale\|ignored attribute' || true
[ $# -gt 0 ] || set -- hoam iram cx4rom dspprog dspdata vram cgram sprbuf regram brr dspnram uart aram bsram oam chdata \
	rangetbl cx4cache gsucache cx4ram
# Intel's model writes a .ver beside each .mif it reads, in every run: each case gets its own copy of the .mif files
for c in "$@"; do for f in $(git ls-files 'rtl/*.mif'); do mkdir -p "$out/w/$c/${f%/*}"; cp "$f" "$out/w/$c/$f"; done; done
for c in "$@"; do echo "$c"; done | xargs -P "${SNES_RAM_JOBS:-8}" -I{} sh -c \
	"cd $out/w/{} && vvp -n $out/tb.vvp +case={} +scale=${SNES_RAM_SCALE:-100} 2>&1 | grep -E '^(PASS|FAIL)|got' > $out/{}.log; cat $out/{}.log"
cat "$out"/*.log > "$out/all"
n=$(grep -c '^PASS ' "$out/all" || true)
if grep -q '^FAIL' "$out/all" || [ "$n" -ne $# ]; then echo "FAIL ($n of $# cases passed)"; exit 1; fi
echo "PASS all $n cases"
