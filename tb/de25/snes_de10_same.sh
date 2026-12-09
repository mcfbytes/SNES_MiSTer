#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The DE10 build is untouched by the DE25 edits to shared files: every Verilog file this branch changed outside
# de25/, sys/ and tb/ (SNES.sv, rtl/); sys/ is the framework's, shown by tb/offstate.sh, preprocessed with MISTER_DE25 undefined, gives the base
# revision's token stream (comments and whitespace aside), by tb/offstate.sh's method (iverilog -E, its tokenizer)
# under every macro set built from the names either revision of the file tests: none, each alone, all, and all
# but each one. A file whose differences are not all inside `ifdef MISTER_DE25 / `ifndef MISTER_DE25 fails, and so
# does one whose stream is the base's with MISTER_DE25 too, unless its edits are comments alone.
# usage: tb/de25/snes_de10_same.sh [BASE]   (default ef6cd9e, T01's head: c61bfd4 plus 3ac236a)
# env:   DE25_TB_OUT (default tb/out/de25); DE25_TB_IMAGE as tb/de25/top.sh, when the host has no iverilog
set -eu
cd "$(dirname "$0")/../.."
BASE=${1:-ef6cd9e}
O=${DE25_TB_OUT:-tb/out/de25}
B="$O/base-$BASE"
if [ -z "${DE25_TB_INNER:-}" ]; then
	files=$(git diff --name-only "$BASE" -- '*.v' '*.sv' '*.vh' ':!de25' ':!sys/de25' ':!sys' ':!tb')
	rm -rf "$B" && mkdir -p "$B"
	# the changed files at the base, beside this tree's sys/: an `include "sys/..." (emu_ports.vh) reads the same
	# text on both sides, since sys/ is the framework's (tb/offstate.sh) and only the core's own edits are compared
	# shellcheck disable=SC2086
	git archive "$BASE" $files | tar -x -C "$B"
	cp -R sys "$B/sys"
	echo "$files" > "$B/.files"
	if ! command -v iverilog >/dev/null; then
		[ -n "${DE25_TB_IMAGE:-}" ] || { echo "tb/de25/de10_same.sh: needs iverilog, or DE25_TB_IMAGE" >&2; exit 2; }
		exec docker run --rm -u "$(id -u):$(id -g)" -e DE25_TB_INNER=1 -e DE25_TB_OUT="$O" -v "$PWD:/w" -w /w \
			"$DE25_TB_IMAGE" sh tb/de25/de10_same.sh "$BASE"
	fi
fi
mkdir -p "$O"; printf '`define BUILD_DATE "000000"' > "$O/build_id.v"
exec python3 -I - "$B" "$O" <<'EOF'
import os, re, subprocess, sys
B, O = sys.argv[1], sys.argv[2]
files = open(os.path.join(B, '.files')).read().split()
TOK = re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\\n])*"|`?[A-Za-z_$][\w$]*|\d[\w\'.]*|\'[sS]?[bodhBODH]\w*|\S', re.S)
def tokens(text):
    return [t for t in TOK.findall(text) if not t.startswith('//') and not t.startswith('/*')]
def pp(path, defs, cwd):
    out = os.path.abspath(os.path.join(O, 'de10_same.pp'))
    r = subprocess.run(['iverilog', '-E', '-I', os.path.abspath(O), '-o', out] + ['-D' + d for d in defs] + [path],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, cwd=cwd)
    return (tokens(open(out, errors='replace').read()), '') if r.returncode == 0 else (None, r.stdout.strip())
checks = fails = 0
if not files:
    print('de10_same: no shared Verilog file differs from the base'); files = []
for f in files:
    names = set()
    for src in (f, os.path.join(B, f)):
        names |= set(re.findall(r'`(?:ifdef|ifndef|elsif)\s+(\w+)', open(src).read()))
    names.discard('MISTER_DE25')
    names = sorted(n for n in names if not re.match(r'LW_\w*_X$|LW_\w*_BUILT$', n))   # the files' own locals
    sets = [('no macro', [])] + [(n, [n]) for n in names] + [('all', names)] + \
           [('all but ' + n, [m for m in names if m != n]) for n in names]
    bad = 0
    for label, defs in sets:
        mine, e1 = pp(os.path.abspath(f), defs, '.')
        theirs, e2 = pp(os.path.abspath(os.path.join(B, f)), defs, B)
        checks += 1
        if mine is None or theirs is None:
            fails += 1; bad += 1; print('FAIL %s [%s]: preprocessor error %s%s' % (f, label, e1, e2)); continue
        if mine != theirs:
            n = next((i for i in range(min(len(mine), len(theirs))) if mine[i] != theirs[i]), min(len(mine), len(theirs)))
            fails += 1; bad += 1
            print('FAIL %s [%s]: token %d differs: ... %s ... base: ... %s ...' %
                  (f, label, n, ' '.join(mine[max(0, n - 6):n + 6]), ' '.join(theirs[max(0, n - 6):n + 6])))
    # and the control: with MISTER_DE25 the stream does differ (the edits are live in the DE25 build), unless the
    # file's edits are comments alone: equal under every set and with MISTER_DE25, its text differing only there
    mine, _ = pp(os.path.abspath(f), names + ['MISTER_DE25'], '.')
    theirs, _ = pp(os.path.abspath(os.path.join(B, f)), names, B)
    checks += 1
    if mine == theirs:
        if not bad and tokens(open(f).read()) == tokens(open(os.path.join(B, f)).read()) and \
           open(f).read() != open(os.path.join(B, f)).read():
            print('ok   %s: comments only, the base\'s token stream under %d macro sets and with MISTER_DE25' %
                  (f, len(sets)))
            continue
        fails += 1; print('FAIL %s: identical with MISTER_DE25 too (the DE25 edits are not live)' % f)
    print('%s %s: the base\'s token stream under %d macro sets (%s), differs with MISTER_DE25' %
          ('ok  ' if not bad else 'FAIL', f, len(sets), ' '.join(names)))
print('%s: de10_same %d checks, %d failures (base %s)' % ('PASSED' if not fails else 'FAILED', checks, fails,
                                                          os.path.basename(B)[5:]))
sys.exit(1 if fails else 0)
EOF
