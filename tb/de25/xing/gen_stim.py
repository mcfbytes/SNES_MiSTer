#!/usr/bin/env python3
# T14a bench only: random controller stimulus, one line per clk_sys cycle (inputs change on clk_sys edges).
# Fields (hex): addr0 din0 rd0 wr0 word0 addr1 din1 rd1 wr1 rfs1 word1
import random, sys
n = int(sys.argv[1]); random.seed(int(sys.argv[2]))
a0s = [random.randrange(0, 1 << 20) for _ in range(6)]
a1s = [random.randrange(0, 1 << 17) for _ in range(6)]
rd0 = rd1 = wr0 = wr1 = 0
mode = 0
for i in range(n):
    if i % 2000 == 0:
        mode = random.randrange(4)
    if mode == 0:      # random levels
        rd0 = random.random() < 0.5; wr0 = random.random() < 0.05
        rd1 = random.random() < 0.3; wr1 = random.random() < 0.2
    elif mode == 1:    # SA-1 / GSU cadence: rd0 every other cycle, ch1 in between
        rd0 = i % 2 == 0; wr0 = 0
        rd1 = i % 8 == 3; wr1 = i % 8 == 6
    elif mode == 2:    # S-CPU-like: R and F pulses, paired WRAM reads at R
        ph = i % 6
        rd0 = ph in (0, 3); rd1 = ph == 0 and random.random() < 0.5; wr1 = ph == 5 and random.random() < 0.3; wr0 = 0
    else:              # download-like writes with refresh
        ph = i % 6
        wr0 = ph == 0; rd0 = ph == 2; rd1 = 0; wr1 = 0
    a0 = random.choice(a0s) if random.random() < 0.7 else random.randrange(0, 1 << 20)
    a1 = random.choice(a1s) if random.random() < 0.7 else random.randrange(0, 1 << 17)
    print("%06x %04x %d %d %d %06x %04x %d %d %d %d" % (a0, random.randrange(65536), rd0, wr0, random.random() < 0.3,
          a1, random.randrange(256), rd1, wr1, random.random() < 0.3, 0))
