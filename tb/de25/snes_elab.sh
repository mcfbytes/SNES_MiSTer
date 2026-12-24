#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Elaborates de25_top with this core by slang: the Verilog files and macros of SNES_DE25.qsf and its qips, the HPS and
# the Altera IP as bench stand-ins. The VHDL entities are unknown modules: their ports are not checked. A net
# used before its declaration is not reported here; the synthesis report's Warning 16788 is the check for those.
# usage: tb/de25/snes_elab.sh   env: DE25_TB_OUT (default tb/out/de25)
set -eu
cd "$(dirname "$0")/../.."
O=${DE25_TB_OUT:-tb/out/de25}/snes_elab; mkdir -p "$O"; O=$(cd "$O" && pwd)
command -v slang >/dev/null 2>&1 || { echo "tb/de25/snes_elab.sh: needs slang" >&2; exit 2; }
printf '`define BUILD_DATE "000000"\n' > "$O/build_id.v"
python3 -I - "$O" <<'PYEOF'
import re, sys
sys.dont_write_bytecode = True
sys.path.insert(0, 'de25/tools')
import qfiles
O = sys.argv[1]
q = open('SNES_DE25.qsf').read()
defs = re.findall(r'^set_global_assignment -name VERILOG_MACRO "([^"]+)"', q, re.M)
es = qfiles.parse('SNES_DE25.qsf')
fs = [e.value for e in es if e.kind in ('VERILOG_FILE', 'SYSTEMVERILOG_FILE')]
names = set()
for e in es:
    if e.kind == 'VHDL_FILE': names |= set(re.findall(r'^\s*entity\s+(\w+)\s+is', open(e.value, errors='replace').read(), re.M | re.I))
s = open('tb/de25/de25_stubs.sv').read()
s, n = re.subn(r'module de25_pll_core\(.*?endmodule\n', '', s, flags=re.S); assert n == 1
s += '''module de25_pll_core(input wire refclk, rst, permit_cal, output wire outclk_0, outclk_1, outclk_2, outclk_3, locked);
assign {outclk_0, outclk_1, outclk_2, outclk_3} = {4{refclk}}; assign locked = ~rst & permit_cal; endmodule
'''
open(O + '/stubs.sv', 'w').write(s)
# main.v is read as Verilog-2001: its port named do is escaped for a SystemVerilog reader
m = open('rtl/main.v').read(); m = re.sub(r'\.do\(', '.\\\\do (', m)
open(O + '/main.v', 'w').write(m)
fs = [O + '/main.v' if f.endswith('rtl/main.v') else f for f in fs]
assert sum(f.endswith('ddram_a5.sv') for f in fs) == 1
open(O + '/args', 'w').write('\n'.join('-D' + d for d in defs) + '\n')
open(O + '/files', 'w').write('\n'.join(['tb/de25/hps_subsys_bfm.sv', O + '/stubs.sv'] + fs) + '\n')
open(O + '/vhdl', 'w').write('\n'.join(sorted(x.lower() for x in names)) + '\n')
print('snes_elab: %d Verilog files, %d macros, %d VHDL entities' % (len(fs), len(defs), len(names)))
PYEOF
# shellcheck disable=SC2046
slang --std 1800-2017 --top de25_top --timescale 1ns/1ps -I . -I "$O" -I sys -I sys/de25 --error-limit 0 -Wno-everything -Wunknown-module \
	--allow-use-before-declare --ignore-unknown-modules -DDE25_PIX_TX_PS=5555 $(cat "$O/args") $(cat "$O/files") > "$O/slang.log" 2>&1 || true
tail -n 1 "$O/slang.log"
fail=0
grep -q '^Build succeeded: 0 errors' "$O/slang.log" || { fail=1; grep ': error' "$O/slang.log" | head -20; }
[ $fail = 0 ] && echo "PASSED: snes_elab" || { echo "FAILED: snes_elab"; exit 1; }
