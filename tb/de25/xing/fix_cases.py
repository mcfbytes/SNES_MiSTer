#!/usr/bin/env python3
# T14a bench only: GHDL rejects a case on std_logic_vector that lists every 0/1 value but no "others" (Quartus
# accepts it). Given GHDL's "missing choice(s)" error lines, add "when others => null;" to that case, in a scratch copy.
import re, sys
for err in sys.stdin:
    m = re.match(r"(.+?):(\d+):\d+:error: missing choice", err)
    if not m:
        continue
    path, line = m.group(1), int(m.group(2))
    src = open(path).read().split("\n")
    depth = 0
    for k in range(line - 1, len(src)):
        s = src[k].strip().lower()
        if re.match(r"case\b", s):
            depth += 1
        if s.startswith("end case"):
            if depth == 0:
                ind = re.match(r"\s*", src[k]).group(0)
                src.insert(k, ind + "\twhen others => null;  -- bench: GHDL needs others")
                break
            depth -= 1
    open(path, "w").write("\n".join(src))
    print("patched", path, line)
