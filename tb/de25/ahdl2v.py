#!/usr/bin/env python3
# Translates the AHDL subset of Quartus 17's generated lpm_divide and a_dpfifo files (db/*.tdf) to bit-level Verilog.
# usage: ahdl2v.py OUT.v FILE.tdf...
import re, sys

def strip(text):
    return "\n".join(l.split("--", 1)[0] for l in text.splitlines())

def rng(s):
    m = re.fullmatch(r"\s*(\d+)\.\.(\d+)\s*", s)
    hi, lo = int(m.group(1)), int(m.group(2))
    assert lo == 0 and hi >= 0, s
    return hi + 1

class Mod:
    pass

def parse_decl_list(s):
    out = []
    for item in s.split(","):
        item = item.strip()
        if not item:
            continue
        m = re.fullmatch(r"(\w+)(?:\[([^\]]*)\])?", item)
        out.append((m.group(1), rng(m.group(2)) if m.group(2) else 1))
    return out

def parse(path):
    raw = open(path).read()
    opts = " ".join(re.findall(r'OPTIONS ALTERA_INTERNAL_OPTION = "([^"]*)"', raw))
    t = strip(raw)
    m = Mod()
    m.funcs = {}
    for f in re.finditer(r"FUNCTION\s+(\w+)\s*\(([^)]*)\)\s*RETURNS\s*\(([^)]*)\)", t):
        m.funcs[f.group(1)] = (parse_decl_list(f.group(2)), parse_decl_list(f.group(3)))
    sd = re.search(r"SUBDESIGN\s+(\w+)\s*\((.*?)\)\s*VARIABLE(.*?)BEGIN(.*)END;", t, re.S)
    m.name = sd.group(1)
    m.ports = []
    for p in sd.group(2).split(";"):
        p = p.strip()
        if not p:
            continue
        n, d = [x.strip() for x in p.split(":")]
        nm = re.fullmatch(r"(\w+)(?:\[([^\]]*)\])?", n)
        m.ports.append((nm.group(1), rng(nm.group(2)) if nm.group(2) else 1, d))
    m.sig = {n: w for n, w, _ in m.ports}
    m.dff = {}
    m.inst = {}
    for v in re.split(r";", sd.group(3)):
        v = " ".join(v.split())
        if not v:
            continue
        mm = re.fullmatch(r"(\w+)(?:\[([^\]]*)\])?\s*:\s*(\w+)(.*)", v)
        n, r, ty, rest = mm.groups()
        w = rng(r) if r else 1
        if ty in ("WIRE", "NODE"):
            m.sig[n] = w
        elif ty == "dffe":
            hi = 'power_up = "high"' in rest
            pu = [1 if hi else 0] * w
            for b in range(w):
                lv = re.search(r"\{-to %s\[%d\]\} POWER_UP_LEVEL=(HIGH|LOW)" % (n, b), opts)
                if lv:
                    pu[b] = 1 if lv.group(1) == "HIGH" else 0
            if re.search(r"\{-to %s\} POWER_UP_LEVEL=HIGH" % n, opts) and not re.search(r"\{-to %s\[" % n, opts):
                pu = [1] * w
            m.dff[n] = (w, pu)
        else:
            assert ty in m.funcs, ty
            m.inst[n] = ty
    m.stmts = [" ".join(s.split()) for s in sd.group(4).split(";") if s.strip()]
    return m

TOK = re.compile(r'\s*(B"[01]*"|\w+(?:\.\w+)?(?:\[[^\]]*\])?(?:\.\w+)?|[()!&#$+\-,])')

class Tr:
    def __init__(self, m, modfuncs):
        self.m = m
        self.tmp = 0
        self.out = []
        self.decl = []

    def ref(self, tok):
        # returns list of bit strings, MSB first
        m = self.m
        if tok.startswith('B"'):
            return ["1'b" + c for c in tok[2:-1]]
        if tok in ("GND",):
            return ["1'b0"]
        if tok in ("VCC",):
            return ["1'b1"]
        if re.fullmatch(r"\d+", tok):
            assert tok in ("0", "1")
            return ["1'b" + tok]
        mm = re.fullmatch(r"(\w+)(?:\.(\w+))?(?:\[([^\]]*)\])?(?:\.(\w+))?", tok)
        base, port, r, attr = mm.groups()
        if port and base in m.dff:
            port, attr = None, port
        if port:  # inst.port[...]
            name = "%s__%s" % (base, port)
            w = self.portw(base, port)
        elif base in m.dff:
            assert attr == "q", tok
            name = base + "_q"
            w = m.dff[base][0]
        else:
            name = base
            w = m.sig[base]
        if r is None or r == "":
            hi, lo = w - 1, 0
        elif ".." in r:
            a, b = r.split("..")
            hi, lo = int(a), int(b)
        else:
            hi = lo = int(r)
        if w == 1 and (r is None or r == ""):
            return [name]
        return ["%s[%d]" % (name, i) for i in range(hi, lo - 1, -1)]

    def portw(self, inst, port):
        ins, outs = self.m.funcs[self.m.inst[inst]]
        for n, w in ins + outs:
            if n == port:
                return w
        raise KeyError(port)

    def parse_expr(self, toks):
        self.toks = toks
        self.i = 0
        v = self.e_or()
        assert self.i == len(toks), toks[self.i:]
        return v

    def peek(self):
        return self.toks[self.i] if self.i < len(self.toks) else None

    def bin(self, a, b, op):
        if len(a) == 1 and len(b) > 1:
            a = a * len(b)
        if len(b) == 1 and len(a) > 1:
            b = b * len(a)
        assert len(a) == len(b), (len(a), len(b))
        return ["(%s %s %s)" % (x, op, y) for x, y in zip(a, b)]

    def e_or(self):
        v = self.e_xor()
        while self.peek() == "#":
            self.i += 1
            v = self.bin(v, self.e_xor(), "|")
        return v

    def e_xor(self):
        v = self.e_and()
        while self.peek() == "$":
            self.i += 1
            v = self.bin(v, self.e_and(), "^")
        return v

    def e_and(self):
        v = self.e_add()
        while self.peek() == "&":
            self.i += 1
            v = self.bin(v, self.e_add(), "&")
        return v

    def e_add(self):
        v = self.e_un()
        while self.peek() in ("+", "-"):
            op = self.toks[self.i]
            self.i += 1
            w = self.e_un()
            assert len(v) == len(w)
            t = "_t%d" % self.tmp
            self.tmp += 1
            self.decl.append("wire [%d:0] %s;" % (len(v) - 1, t))
            self.out.append("assign %s = {%s} %s {%s};" % (t, ", ".join(v), op, ", ".join(w)))
            v = ["%s[%d]" % (t, k) for k in range(len(v) - 1, -1, -1)]
        return v

    def e_un(self):
        t = self.peek()
        if t == "!":
            self.i += 1
            return ["~" + x for x in self.e_un()]
        if t == "(":
            self.i += 1
            parts = [self.e_or()]
            while self.peek() == ",":
                self.i += 1
                parts.append(self.e_or())
            assert self.peek() == ")"
            self.i += 1
            return [b for p in parts for b in p]
        self.i += 1
        return self.ref(t)

def translate(m, mods):
    tr = Tr(m, mods)
    L = []
    pl = ", ".join(n for n, _, _ in m.ports)
    L.append("module %s(%s);" % (m.name, pl))
    for n, w, d in m.ports:
        L.append("%s %s%s;" % ("input" if d == "input" else "output", "[%d:0] " % (w - 1) if w > 1 else "", n))
    pnames = {n for n, _, _ in m.ports}
    for n, w in m.sig.items():
        if n not in pnames:
            L.append("wire %s%s;" % ("[%d:0] " % (w - 1) if w > 1 else "", n))
    clk = None
    for n, (w, pu) in m.dff.items():
        L.append("reg [%d:0] %s_q = %d'b%s;" % (w - 1, n, w, "".join(str(b) for b in reversed(pu))))
        L.append("wire [%d:0] %s_d; wire [%d:0] %s_ena;" % (w - 1, n, w - 1, n))
    for i, f in m.inst.items():
        ins, outs = m.funcs[f]
        for p, w in ins + outs:
            L.append("wire %s%s__%s;" % ("[%d:0] " % (w - 1) if w > 1 else "", i, p))
        L.append("%s %s(%s);" % (f, i, ", ".join(".%s(%s__%s)" % (p, i, p) for p, _ in ins + outs)))
    body = []
    for s in m.stmts:
        lhs, rhs = [x.strip() for x in s.split("=", 1)]
        toks = TOK.findall(rhs)
        assert "".join(toks).replace(" ", "") == rhs.replace(" ", ""), (rhs, toks)
        mm = re.fullmatch(r"(\w+)(?:\.(\w+))?(?:\[([^\]]*)\])?(?:\.(\w+))?", lhs)
        base, port, r, attr = mm.groups()
        if port and base in m.dff:
            port, attr = None, port
        if base in m.dff:
            if attr in ("clrn", "prn"):
                assert rhs == "(! aclr)", s
                continue
            if attr == "clk":
                clk = rhs
                continue
            assert attr in ("d", "ena"), s
            w = m.dff[base][0]
            tgt = "%s_%s" % (base, attr)
        elif port:
            tgt = "%s__%s" % (base, port)
            w = tr.portw(base, port)
        else:
            tgt = base
            w = m.sig[base]
        if r and ".." not in r:
            bits = [int(r)]
        elif r:
            a, b = r.split("..")
            bits = list(range(int(a), int(b) - 1, -1))
        else:
            bits = list(range(w - 1, -1, -1))
        v = tr.parse_expr(toks)
        if len(v) == 1 and len(bits) > 1:
            v = v * len(bits)
        assert len(v) == len(bits), (s, len(v), len(bits))
        for b, e in zip(bits, v):
            if w == 1 and not r:
                body.append("assign %s = %s;" % (tgt, e))
            else:
                body.append("assign %s[%d] = %s;" % (tgt, b, e))
    assert m.sig.get("aclr") is None or "assign aclr = 1'b0;" in body
    L += tr.decl + tr.out + body
    for n, (w, _) in m.dff.items():
        if not any(x.startswith(("assign %s_ena[" % n, "assign %s_ena =" % n)) for x in body):
            L.append("assign %s_ena = {%d{1'b1}};" % (n, w))
        L.append("always @(posedge %s) %s_q <= (%s_d & %s_ena) | (%s_q & ~%s_ena);" % (clk, n, n, n, n, n))
    L.append("endmodule")
    return "\n".join(L) + "\n"

if __name__ == "__main__":
    out = sys.argv[1]
    mods = [parse(p) for p in sys.argv[2:]]
    with open(out, "w") as f:
        f.write("// generated by ahdl2v.py from Quartus 17 db/*.tdf; simulation reference only\n`timescale 1 ps / 1 ps\n")
        for m in mods:
            f.write(translate(m, mods))
