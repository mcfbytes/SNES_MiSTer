#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# Maps every RAM instance of the SNES core to its DE25 form (de25/SPEC.md 5.3) and fails on one it does not know.
# usage: tb/de25/snes_ram_sites.py [REPO_ROOT]   (prints one line per site, then PASS <n> or FAIL)
import os, re, sys

root = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..')
ENTS = ('spram', 'spram_sz', 'dpram', 'dpram_dif', 'dpram_difclk', 'mlab', 'cx4cache')
# the DE10 wrappers' own files: their internal instances are not sites
SKIP = {'rtl/bram.vhd', 'rtl/mlab.vhd', 'rtl/chip/CX4/cx4cache.vhd'}

# Generic order per entity, as rtl/bram.vhd and rtl/mlab.vhd declare them (positional maps rely on it).
GEN = {
    'spram':        ['addr_width', 'data_width', 'mem_init_file', 'mem_name'],
    'spram_sz':     ['addr_width', 'data_width', 'numwords', 'mem_init_file', 'mem_name'],
    'dpram':        ['addr_width', 'data_width', 'mem_init_file'],
    'dpram_dif':    ['addr_width_a', 'data_width_a', 'addr_width_b', 'data_width_b', 'mem_init_file'],
    'dpram_difclk': ['addr_width_a', 'data_width_a', 'addr_width_b', 'data_width_b', 'mem_init_file'],
    'mlab':         ['addr_width', 'data_width'],
    'cx4cache':     [],
}
DEF = {'addr_width': 8, 'data_width': 8, 'mem_init_file': ' ', 'mem_name': 'MEM', 'addr_width_a': 8, 'data_width_a': 8,
       'addr_width_b': 8, 'data_width_b': 8}

# Known shapes: (entity, shape) -> (form, OLD, what). OLD = old data on the cross-port read (5.3, mixed-port table).
KNOWN = {
    ('spram', (5, 8, False)):                ('F1', 0, 'PPU HOAM'),
    ('spram', (11, 8, False)):               ('F1', 0, 'SA-1 IRAM'),
    ('spram', (10, 24, True)):               ('F1i', 0, 'CX4 DATA_ROM'),
    ('spram_sz', (13, 24, 8096, True)):      ('F1i', 0, 'DSPn PROG_ROM'),
    ('spram_sz', (13, 16, 7168, True)):      ('F1i', 0, 'DSPn DATA_ROM'),
    ('dpram', (15, 8, False)):               ('F2', 0, 'VRAM'),
    ('dpram', (8, 15, False)):               ('F2', 0, 'PPU CGRAM'),
    ('dpram', (8, 9, False)):                ('F2', 0, 'PPU SPR_BUF'),
    ('dpram', (7, 8, False)):                ('F2', 1, 'DSP REGRAM'),
    ('dpram', (7, 16, False)):               ('F2', 1, 'DSP BRR_BUF'),
    ('dpram', (11, 8, False)):               ('F2', 1, 'DSPn DATA_RAML/H'),
    ('dpram', (9, 8, False)):                ('F2', 0, 'UART buffers (miracle, sni)'),
    ('dpram', (10, 8, True)):                ('F5', 0, 'BS-X CH_DATA'),
    ('dpram_dif', (16, 8, 15, 16, False)):   ('F3', 0, 'ARAM'),
    ('dpram_dif', (18, 8, 17, 16, False)):   ('F3', 1, 'BSRAM'),
    ('dpram_dif', (8, 16, 7, 32, False)):    ('F4', 1, 'PPU OAM'),
    ('dpram_difclk', (9, 8, 9, 8, False)):   ('F6', 0, 'GSU CACHE'),
    ('dpram_difclk', (12, 8, 12, 8, False)): ('F7', 0, 'CX4 DATA_RAM'),
    ('mlab', (5, 7)):                        ('F8', 0, 'PPU RANGE_TBL'),
    ('cx4cache', ()):                        ('F8', 0, 'CX4 CACHEL/H'),
}
# ports the DE25 forms do not carry (the DE10 clock enables and chip selects): a site must leave them open
NOCONN = {'enable', 'enable_a', 'enable_b', 'cs', 'cs_a', 'cs_b'}

fails = []

def split_top(s):
    out, depth, cur = [], 0, ''
    for ch in s:
        if ch == '(':
            depth += 1
        elif ch == ')':
            depth -= 1
        if ch == ',' and depth == 0:
            out.append(cur.strip()); cur = ''
        else:
            cur += ch
    if cur.strip():
        out.append(cur.strip())
    return out

def paren(s, i):
    # s[i] == '(' ; returns the text inside and the index after the matching ')'
    depth = 0
    for j in range(i, len(s)):
        if s[j] == '(':
            depth += 1
        elif s[j] == ')':
            depth -= 1
            if depth == 0:
                return s[i + 1:j], j + 1
    raise ValueError('unbalanced')

def num(v, params):
    v = v.strip().strip('"')
    if re.fullmatch(r'\d+', v):
        return int(v)
    if v in params:
        return params[v]
    return v

def shape(ent, g):
    init = g.get('mem_init_file', ' ').strip() != ''
    if ent in ('spram', 'dpram'):
        return (g['addr_width'], g['data_width'], init)
    if ent == 'spram_sz':
        return (g['addr_width'], g['data_width'], g['numwords'], init)
    if ent in ('dpram_dif', 'dpram_difclk'):
        return (g['addr_width_a'], g['data_width_a'], g['addr_width_b'], g['data_width_b'], init)
    if ent == 'mlab':
        return (g['addr_width'], g['data_width'])
    return ()

def strip_comments(text, vhdl):
    if vhdl:
        return re.sub(r'--[^\n]*', '', text)
    text = re.sub(r'/\*.*?\*/', '', text, flags=re.S)
    return re.sub(r'//[^\n]*', '', text)

sites = []
for dp, dn, fn in os.walk(root):
    rel_dir = os.path.relpath(dp, root)
    if rel_dir.split(os.sep)[0] in ('.git', 'sys', 'de25', 'tb', 'output_files', 'qdb', 'tmp-clearbox', 'releases'):
        dn[:] = []
        continue
    for f in sorted(fn):
        rel = os.path.normpath(os.path.join(rel_dir, f))
        if rel in SKIP or not re.search(r'\.(vhd|sv|v)$', f):
            continue
        raw = open(os.path.join(dp, f), errors='replace').read()
        vhdl = f.endswith('.vhd')
        text = strip_comments(raw, vhdl)
        if vhdl:
            pat = re.compile(r'(\w+)\s*:\s*entity\s+work\.(' + '|'.join(ENTS) + r')\b', re.I)
        else:
            pat = re.compile(r'^\s*(' + '|'.join(ENTS) + r')\b\s*(#\s*\(|\w)', re.M)
        for m in pat.finditer(text):
            line = text.count('\n', 0, m.start(1)) + 1
            g, ports, i = {}, {}, m.end()
            if vhdl:
                label, ent = m.group(1), m.group(2).lower()
                rest = text[i:]
                gm = re.match(r'\s*generic\s+map\s*\(', rest, re.I)
                if gm:
                    inner, k = paren(rest, gm.end() - 1)
                    for n, a in enumerate(split_top(inner)):
                        if '=>' in a:
                            k2, v = [x.strip() for x in a.split('=>', 1)]
                            g[k2.lower()] = num(v, {})
                        else:
                            g[GEN[ent][n]] = num(a, {})
                    rest = rest[k:]
                pm = re.match(r'\s*port\s+map\s*\(', rest, re.I)
                inner, _ = paren(rest, pm.end() - 1)
                for a in split_top(inner):
                    lhs, rhs = [x.strip() for x in a.split('=>', 1)]
                    ports[re.sub(r'^\w+\((\w+)\)$', r'\1', lhs).lower()] = rhs
            else:
                ent = m.group(1).lower()
                rest = text[m.start() + len(m.group(0)) - len(m.group(2)):]
                pm = re.match(r'#\s*\(', rest)
                params = {k: int(v) for k, v in re.findall(r'localparam\s+(\w+)\s*=\s*(\d+)', text)}
                if pm:
                    inner, k = paren(rest, pm.end() - 1)
                    for n, a in enumerate(split_top(inner)):
                        a = a.strip()
                        mm = re.match(r'\.(\w+)\s*\((.*)\)$', a, re.S)
                        if mm:
                            g[mm.group(1).lower()] = num(mm.group(2), params)
                        else:
                            g[GEN[ent][n]] = num(re.sub(r'\s', '', a).replace('BSRAM_BITS-1', str(params.get('BSRAM_BITS', 0) - 1)), params)
                    rest = rest[k:]
                im = re.match(r'\s*(\w+)\s*\(', rest)
                label = im.group(1)
                inner, _ = paren(rest, im.end() - 1)
                for a in split_top(inner):
                    mm = re.match(r'\.(\w+)\s*\((.*)\)$', a.strip(), re.S)
                    if mm:
                        ports[mm.group(1).lower()] = mm.group(2).strip()
            for k, v in DEF.items():
                if k in GEN[ent] and k not in g:
                    g[k] = v
            if ent == 'spram_sz' and 'numwords' not in g:
                g['numwords'] = 2 ** g['addr_width']
            for k in list(g):
                if isinstance(g[k], str) and re.fullmatch(r'\d+', g[k]):
                    g[k] = int(g[k])
            sites.append((rel, line, label, ent, g, ports, text))

for rel, line, label, ent, g, ports, text in sites:
    try:
        sh = shape(ent, g)
    except KeyError as e:
        fails.append(f'{rel}:{line} {label}: generic {e} unresolved')
        continue
    key = (ent, sh)
    if key not in KNOWN:
        fails.append(f'{rel}:{line} {label}: {ent} {sh} has no DE25 form')
        continue
    form, old, what = KNOWN[key]
    bad = sorted(p for p in ports if p in NOCONN)
    if bad:
        fails.append(f'{rel}:{line} {label}: drives {bad}, which the DE25 form does not carry')
    if form in ('F1i', 'F5') and any(p.startswith(('wren', 'data')) for p in ports):
        fails.append(f'{rel}:{line} {label}: an init-file RAM written by its site (the form is benched read-only)')
    if form == 'F6':
        for p, c in (('wren_a', r"'0'"), ('data_a', r'x"00"')):
            sig = ports.get(p)
            drv = re.findall(r'\b' + re.escape(sig or '') + r'\s*<=\s*([^;]+);', text) if sig else []
            if sig and (len(drv) != 1 or drv[0].strip().lower() != c.lower()):
                fails.append(f'{rel}:{line} {label}: F6 needs {p} constant {c}, found {drv}')
    if form == 'F7' and 'clock2x' not in ports:
        fails.append(f'{rel}:{line} {label}: F7 needs clock2x (the 2x clock) connected')
    print(f'{rel}:{line}\t{label}\t{ent} {sh}\t-> {form}{" OLD" if old else ""}\t{what}')

# The VHDL's OLD table (old_for in de25/rtl/snes_ram_a5.vhd) must name the same dpram_dif shapes as KNOWN.
vh = open(os.path.join(root, 'de25/rtl/snes_ram_a5.vhd')).read()
vold = set()
for a, b, c, d in re.findall(r'if awa = (\d+) and dwa = (\d+) and awb = (\d+) and dwb = (\d+) then return 1', vh):
    vold.add((int(a), int(b), int(c), int(d)))
kold = set()
for (ent, sh), (form, old, what) in KNOWN.items():
    if old and ent == 'dpram':
        kold.add((sh[0], sh[1], sh[0], sh[1]))
    elif old and ent == 'dpram_dif':
        kold.add(sh[:4])
if vold != kold:
    fails.append(f'old_for in snes_ram_a5.vhd {sorted(vold)} != this table {sorted(kold)}')

seen = {(e, shape(e, g)) for _, _, _, e, g, _, _ in sites if (e, shape(e, g)) in KNOWN}
for k in KNOWN:
    if k not in seen:
        fails.append(f'shape {k} in the table has no site (stale row)')

for f in fails:
    print('FAIL', f)
print(f'FAIL {len(fails)} problem(s)' if fails else f'PASS {len(sites)} sites, {len(seen)} shapes')
sys.exit(1 if fails else 0)
