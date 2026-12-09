# Wave 1 notes

## 2026-12-08 T01-T03

### T01
- Cherry-pick of 3ac236a applied cleanly (new hash ef6cd9e). `git diff c61bfd4 --stat`: `.gitignore`, `SNES.sv` (+35/-9 in the pick), `de25/SPEC.md`, as the spec says.

### T02
- Deviation: `tb/static.sh` and `tb/offstate.sh` read `Template.sv`, `Template.qsf` and `files.qip` from the repository root and the base `d6324f2` from git; neither exists in this core (SNES.sv, and d6324f2 is not an object here). They cannot run in this tree as it stands.
  Run instead in `/mnt/source/scratch-snes-t02` (a clone of the framework at 8b290c9 with this tree's `sys/` and `tb/` copied over it; `git status` there showed no difference from the framework): `static.sh` PASSED 10614 checks, 0 failures; `offstate.sh` PASSED 1686 checks, 0 failures (oss-cad-suite iverilog).
- `diff -rq` of `sys docs tb de25` against the framework: differs only by `de25/SPEC.md` (ours) and framework paths that are untracked there (`tb/out`, `de25/baseline*`, `de25/ip/*` generated dirs) or the three excluded core files (`core_mhz`, `files_de25.qip`, `rtl/pll.sv`; T07 writes this core's own). The tracked `de25/ip/make-ip.sh` was copied.
- `tb/de25/snes_de10_same.sh`: pathspec gains `':!sys'`, default base ef6cd9e. Run on the current tree: no shared Verilog file differs, PASSED 0 checks. It becomes meaningful once T04/T12 edit `rtl/` and `SNES.sv`.
- `sys/` also deleted files the framework no longer has (a wholesale replace, as specified).

### T03
Sheet: `~/de25-resource-packages/DE25-Nano_revB_v.1.0.0_ResourcePackage/Datasheet/Memory/42-45VM16320G.pdf`, IS42/45VM16320G Rev. 0A, May 2024, marked PRELIMINARY. The package does not name the board part's speed grade; the -6 column is used as the spec does. Text extracted with ghostscript; Figure 6 read from a render of page 10. Page numbers are the sheet's own.

Findings that change the plan:
- **tRRD is 12 ns min (p.22); the controller issues two ACTIVEs 11.64 ns apart (1 clock).** 0.36 ns short. Section 2.2 updated (R2 and 2.5 text not changed): the tester's phase B result and the late-ch1 schedule (2.5) are the remedy path, with S-C only if that fails.
- **tRAS 42 ns min (p.22); auto-precharge lands 23.28 ns after ACTIVE. The sheet is silent on whether auto-precharge waits for tRAS.** UNKNOWN. Only a PRECHARGE command is declared illegal before tRAS (p.12, p.15 note 7).
- tRFC is 80 ns, not 72 (model value): our REFRESH-to-ACTIVE is 81.48 ns, met by 1.5 ns.
- tIH (command/address/data hold) is 1.0 ns, not 0.8: command-hold edge now about 10.6 ns (328 degrees).
- tAC counts from the edge CL - 1 after READ (Figure 6, p.10): the spec's reading holds. tOH 2.5 ns (30 pF load, p.20) / 1.8 ns no load; tHZ2 is 8 ns (the model has 6).
- Not on the sheet: extended-mode power-up defaults (the sheet says only that the mode register powers up unknown and must be loaded, p.8).

Sim model parameters, -6 grade at CL2 (ps), for T04's `sdr_model.sv`:
```
TCK 11640  TAC 8000  TOH 2500 (1800 unloaded)  TLZ 1000  THZ 8000
TRCD 18000  TRP 18000  TRC 60000  TRAS 42000  TRRD 12000  TWR 15000  TDAL 30000
TRFC 80000  TIS 1500  TIH 1000  TREF 64 ms / 8192 rows
CL3 for reference: TCK 6000  TAC 5500  THZ 5500
```
Not set by the sheet: lockout behaviour (keep the `NO_TRAS_LOCKOUT` switch and report both).

Open: whether the figures should be re-checked against the final (non-preliminary) sheet; the one in the package is Rev. 0A.

## 2026-12-08 T07

- Files: `SNES_DE25.qpf`, `SNES_DE25.qsf` (from NES's, macros of 4.2, phase-2 macros and the five levers as comments, no `MISTER_LW_EVT`), `de25/files_de25.qip`, `de25/core_mhz` (3.2), `de25/rtl/pll.sv` (NES's wrapper: `por` + `de25_pll_core`, ports `refclk rst outclk_0..3 locked`).
- `files_de25.qip` is `files.qip` and its three sub-qips flattened, the six VHDL packages first, `-library work` on every VHDL file (all the core's VHDL is `work`). Left out: `rtl/pll.qip`, `rtl/bram.vhd`, `rtl/mlab.vhd`, `rtl/chip/CX4/cx4cache.vhd` (replaced by `de25/rtl/snes_ram_a5.{sv,vhd}`, T08/T09), and the framework's `ram_a5.*`. `SNES.sdc` becomes `SNES_DE25.sdc` (T13). The shared video files are the six NES lists (`video_freak`, `video_mixer`, `video_freezer`, `gamma_corr`, `scandoubler`, `hq2x`).
- Not yet replaced (T10 owns them, still the DE10 files here): `msu_fifo.v` (dcfifo), `SPC7110_FIFO.vhd`, `SA1MULT.vhd`, `SPC7110_MULDIV.vhd`. T10 must swap them in this qip.
- `lint-a5.sh --allow-missing`: (S), (W), (M) pass; file list resolves to 78 SV/V files. Its one ERROR is `rtl/sdram.sv:527` altddio_out (T04). Listed: `de25/rtl/snes_ram_a5.sv` missing (T08; `.vhd` is not checked by lint), the `(1)` initial values of the spec's list (T11/T12), (H) and (P) (no baseline, no fit).
- `pll-search.py 85.90908 42.95454 21.47727 85.90908` reproduces M 189, N 5, C 22/44/88/22, +0.13 ppm. The IP was not generated and no simulation of `pll.sv` ran (`de25_pll_core` comes from `make-ip.sh`).
- Deviation: the qsf has no `SNES_Q13`-style DE10 changes; `SNES.qsf`/`SNES.qpf` untouched.

## 2026-12-08 T04

`rtl/sdram.sv` DE25 form and `tb/de25/snes_sdram.sh` (+ `snes_sdram_tb.sv`, `snes_sdram_model.sv`). Icarus 14 from
oss-cad-suite; `tb/de25/snes_sdram.sh` with defaults PASSED in 5.5 minutes:
- (a) token stream = base under 12 macro sets. (b) 1,000,087 requests (SNI 25,745, pairs 108,286, 120 downloads at
  GAP 4/6, 63 clears, 1,020 refresh windows), 13.86 M clk_mem edges, every pin incl. resolved DQ and SDRAM_CLK and
  dout0/dout1/sni_dout/sni_ready equal at both edges of every clk_mem cycle: 0 differences.
- (c) all registers X, 3-clock init pulse: init_done at edge 195, then 200/200 words written and read back; the DE10
  text from the same X start never finishes.
- (d) 300,009 SNES-shaped requests: tRCD/tRP(ACTIVE)/tRC/tRFC 0 in both texts; tRRD 18,820 (every ch0-read +
  ch1-read pair); 252,868 of 252,868 auto-precharge accesses precharge before tRAS without a lockout; 1 REFRESH
  inside tRP of a bank 2 write's precharge (below). Commands: one PRECHARGE, one MRS (CL2), no EMRS.
- (e)-(g) 300,009 requests each, at 6747 ps: 0 differences under each arm's rule, every ch0 read checked at M8 and
  every ch1 read at M12 against the chip's word (141,204 and 35,387, 0 wrong); late ch1 and S-A2 tRRD 0 (shortest
  ACT-ACT 34.92 ns); S-A2's source assertion 0.

Edits of 2.3 made: #1 (`clk_ph`, `de25_sdram_clk`), #2 (`dq_out`/`dq_oe`), #3 (`rbuf` every clock), #4 (module
scope), #7 (DEBUG `cnt`), #8 (`SNES_DE25_CH1_LATE`, not built), plus S-A2 (`SNES_DE25_SDRAM_SA2`, not built). #5 is
`SNES.sv` (T12). #6 is a fit-report check (T15).

Deviations and additions:
- **Init hold (not in 2.3).** Acceptance (c) (all registers X, then an init pulse) cannot pass with the DE10 text:
  `init_state` X never counts. Under `MISTER_DE25`, `init` held high now holds `init_state` at IDLE, `reset` at 31 and
  `init_done` at 0, and `!init_done` also clears the two SNI pending flags. After the fall the sequence is the DE10's
  power-up sequence. (b) therefore runs with `init` at 0, as the DE10's `SNES.sv` wires it (`.init(0)`), every
  clk_mem edge compared from time 0.
- **`SDRAM_nCS`** is `output reg` under `MISTER_DE25` (the DE10 text writes a net procedurally).
- **S-B (e) is a bench arm, not RTL**: one clk_mem register on rd0/wr0/rd1/wr1/rfs1 in front of the DE25 controller
  (`SB=1`). If chosen, that register goes in `SNES.sv`. Result: equal at every rising clk_sys edge and at the falling
  edges M6/M10; **not equal at the falling edge M2 after a ch0 request**, in the byte-lane select only (`word[0]`
  loads at M2 instead of M1, applied to the word the controller still holds). The bench counts these separately. S-B
  is cycle-equal only if T14a shows no falling-edge ROM_Q consumer at M2 (or that one ignores the value). Second
  S-B hazard, seen in a 3x10^5 run and then classified by the bench: during a download, an idle refresh's strobe
  (`dl_idle_rfs`, clk_sys) can rise one clk_mem before `sdram_download_addr` loads a new word (`ioctl_wr` in the same
  clk_sys); the DE10 controller takes the old address (a refresh), S-B the new one (a read), and `addr[0]` differs
  until the next ch0 read. If S-B is chosen, the download address must be held or registered with the strobes.
- **Late ch1 (f)** moves only a ch1 read paired with a ch0 read of a new word (ACT M4, READ M6, capture M9,
  `dout_buf[1]` M10). A ch1 write paired with a ch0 read is already M6/M8 (no tRRD problem) and is left. A ch1 access
  paired with a ch0 **write** is not handled: wr0+wr1 puts ACTIVEs at M1/M2 (tRRD), and wr0+rd1 in the DE10 text issues
  ch0's ACTIVE twice (M1 and M5, the second to an open bank). T14a must show both pairs unreachable.
- **S-A2 (g)** makes every ch1 read late (not only paired ones; a solo one would load `rbuf` at M7, one clk_mem before
  a clk_sys edge, and break (g)'s assertion), holds the select from M6 and moves `dout_buf[0]`'s load and the
  select's fall to M8. It needs: no request on the clk_sys edge after any ch1 read (stricter than 2.5's paired rule).
- **Arm stimulus (mode 1)**: requests on rising clk_sys edges only, ch0 at least 2 clk_sys apart, ch1 at least 6
  clk_sys apart (S-CPU and DMA cycles; at 2 clk_sys the DE10 schedule itself breaks tRC on bank 2), no SNI. Mode 0 ((b)) has everything incl. SNI and launches at any clk_mem edge.
- **Model** (`snes_sdram_model.sv`, from `B/nesctl-tester/sdr_model.sv`): T03 figures, tRRD counter, EMRS count,
  `NO_TRAS_LOCKOUT`, a "WRITE while the chip drives DQ" counter. **Fixed a fault of the original for back-to-back
  reads** (never issued by NES's controller): the next READ's lead-in noise started at tLZ and so overwrote the
  previous word before its tOH, and its bus release could switch the next read's data off. Noise now starts at tOH
  and the release waits for the last read. T05 must use this model, not the original.
- **Icarus form**: the script rewrites its preprocessed copies (`'{2{0}}`, the `state[5]` struct array, `inout reg`,
  `SDRAM_nCS`) and moves `old_sni_rd/old_sni_wr` and `out_read/out_sni` above their first use. Those two
  declared-after-use sites are still in `rtl/sdram.sv` (both texts): T11's to fix. The DE10 `altddio_out` is a bench
  model unless `ALTERA_MF_V` is given (not on this host).

Findings:
- **The controller never loads the extended mode register** (LOAD MODE only with BA 0), and its init issues no AUTO
  REFRESH between PRECHARGE ALL and LOAD MODE (the RESET frames are NOPs; one REFRESH comes before PRECHARGE only when
  `mode` powers up as 0). DE10-identical; the sheet gives no EMRS power-up default (T03). Left as is: changing it
  changes the pins at init. Owner/T05 to decide whether the tester should try an EMRS.
- **tRP before a REFRESH**: a REFRESH frame 2 clk_sys after a ch0-read + ch1-write pair (ch1 WRITE with auto
  precharge at M8, REFRESH at M10, 23.28 ns later) refreshes while bank 2 is still precharging (tDPL 15 ns + tRP 18 ns;
  also under tDAL 30 ns). The bench reaches it when a refresh-window repeat follows such a pair at SA-1 cadence; both
  texts do it (it is the DE10 schedule). The model counts it apart from the ACTIVE-side tRP. T14a: whether S-CPU
  WRAM writes can fall 2 clk_sys before a refresh-window ROM repeat (an SA-1 or GSU fetch while the S-CPU refreshes).
- tRRD: in the DE10 schedule every ch0-read + ch1-read pair has its ACTIVEs 11.64 ns apart (counted by the model);
  late ch1 and S-A2 make the shortest ACT-ACT 34.92 ns with 0 tRRD counts on the same traffic.
- Every auto-precharge access precharges before tRAS unless the part locks out (the count equals all accesses).
- `lint-a5.sh --strict --allow-missing`: no finding in `rtl/sdram.sv` (the run fails on other tasks' files).

## 2026-12-08 T14a

- Out: `de25/SDRAM-AUDIT.md`; bench `tb/de25/snes_xing.sh` with `tb/de25/xing/`. Acceptance bench: the SA-1's ROM
  latches are at M8 (10 214 in 2 ms), and a 2-`clk_mem` delay on `dout0` makes 3 672 of them stale.
- Deviation: the bench is GHDL plus Verilator, not the framework's SystemVerilog-only flow. The core is VHDL, and
  `sdram.sv` is checked against its VHDL port (`xing/sdram_vis.vhd`) first: identical over 791 986 `clk_mem` cycles.
- Deviation: bench-only edits to a scratch copy of the RTL. `xing/fix_cases.py` adds `when others => null` to one
  two-bit case (`CPU.vhd:569`) that GHDL rejects. `xing/probe.py` copies internal signals into a package, because
  GHDL's external names fail at run time. BRAMs and the SA-1 multiplier are behavioural (`xing/bram_beh.vhd`).
- Deviation: line numbers are ef6cd9e's (T01's tree, after 3ac236a), not SPEC.md's `S/` numbers.
- Found: CPU Turbo and SuperFX Turbo each create M8 consumers that normal speed does not have. The SA-1 has M8
  consumers at normal speed, both its own and the S-CPU's on FastROM. The CX4 is open (`WS1` < 2).
- Late-ch1's two conditions both hold (minimums: 4 `clk_sys` for (a), 6 `clk_sys` for (b)). With the SA-1, an
  unpaired ch1 is followed by ch0 one `clk_sys` later.
- For T04: no falling-edge `ROM_Q` consumer (S-B's M2 question); ch0-write pairs unreachable; S-A2's condition
  fails (a ch0 read one `clk_sys` after an unpaired ch1 read: SA-1, GSU).

## 2026-12-08 T10

Files: `de25/rtl/snes_mf_a5.sv` (`snes_div_a5`, `snes_fifo_a5`, `msu_fifo`), `de25/rtl/snes_mf_a5.vhd` (`SA1MULT`,
`SPC7110_UMULT`, `SPC7110_SMULT`, `SPC7110_UDIV`, `SPC7110_SDIV`, `SPC7110_FIFO`: the DE10 entity names and ports),
`de25/files_de25.qip` (the two listed after `snes_ram_a5.*`; `SA1MULT.vhd`, `SPC7110_FIFO.vhd`, `SPC7110_MULDIV.vhd`
and `msu_fifo.v` no longer listed), bench `tb/de25/snes_mf.sh` with `snes_mf_tb.sv` (Icarus), `snes_mf_net_tb.sv`
(Verilator) and `ahdl2v.py`.

**Contract of the replacements.**
- `lpm_mult` 16x16, no pipeline (SA-1 signed; SPC7110 unsigned and signed): `numeric_std` products in the VHDL.
- `LPM_DIVIDE` 32/16, `LPM_PIPELINE 8`, `LPM_REMAINDERPOSITIVE=TRUE`: `snes_div_a5`, 8 register ranks of 4 restoring
  rows each, written from the netlist Quartus 17 generated on the DE10 (`D10/db/alt_u_div_{gkf,ucg}.tdf`,
  `sign_div_unsign_{v8i,pqh}.tdf`, `lpm_divide_{jpr,dbr}.tdf`: jpr = `SPC7110_UDIV`, dbr = `SPC7110_SDIV`, from the
  DE10 map report). The signed form keeps the netlist's operand handling: a negative numerator is one's-complemented,
  the quotient complemented back, the remainder taken as `|d| - r - 1`.
- **Division by zero** (the 220model gives X; the core does not guard it, `SPC7110.vhd:268-271`): the DE10 array
  subtracts 0 on every row. Unsigned: quotient `FFFFFFFF`, remainder `numer[15:0]`. Signed: numerator >= 0 gives
  `FFFFFFFF` and `numer[15:0]`; negative gives `00000000` and `numer[15:0]`. Shown against the netlist itself.
- `scfifo` 32x8 show-ahead (`SPC7110_FIFO`): `snes_fifo_a5` is `D10/db/a_dpfifo_ha91.tdf` transcribed (its
  counters, usedw flags, `wait_state` and RAM with a registered read address). Agilex inference: one write and one
  read port on one clock; same-address collision answered old-data in simulation (the DE10 RAM is DONT_CARE there,
  and the netlist holds `empty` high through it).
- `dcfifo` 1024x32 (`msu_fifo`): the same core at `WIDTHU` 10, one clock (`rdclk` unused: `msu_audio.v:208-222`
  drives `clk` into both), `aclr` an asynchronous clear of the pointers and flags. `rdusedw` = `wrusedw`.
- `altdpram` (`mlab.vhd`, `cx4cache.vhd`) is T08's form F8 in `snes_ram_a5.*`, not here (spec 5.3): no duplicate
  entities.

**Acceptance** (spec T10: 5.3's "must match" against `altera_mf.v` and `220model.v`, 10^6 vectors each with corners).
Models: Quartus Pro 26.3's `altera_mf.v` and `220model.v` (copied from the image `de25/quartus-pro:26.3.0.114-agilex5`,
`/opt/altera/ip/altera/ethernet/eth_f/example_project/common/`; the image has no `eda/sim_lib`), not committed.
Icarus 14 and Verilator 5.053 from oss-cad-suite, yosys 0.69 + ghdl plugin (GHDL 5) to turn the VHDL entities into
Verilog for Icarus. Run: `tb/de25/snes_mf.sh <altera_mf.v> <220model.v> /mnt/source/SNES_MiSTer-upstream-build/db`.
Result, `SNES_MF_N=1000000`, PASS, 5 min:
- mult: 3,000,432 compares (each entity against `lpm_mult` with its wrapper's generics; 144 corner pairs of
  0, 1, 2, 7FFF, 8000, 8001, FFFF, FFFE, ... plus 10^6 random with corners mixed in): 0 mismatches.
- div: 10^6 clocks, new operands most clocks, held runs as `SPC7110.vhd` holds them; against a golden from the
  operands of exactly 8 clocks earlier (latency) and the 220model (skipped only where it gives X: 63,410 divisions
  by zero): 3,873,152 compares, 0 mismatches. Against the DE10 netlists (`divnet`, Verilator; Icarus needs about
  0.5 s a clock on the bit-level netlist): 10^6 clocks, 46,012 by zero, 1,999,984 compares, 0 mismatches.
- scfifo: 10^6 clocks of random traffic in fill, drain, balanced and full-pressure phases, `sclr` 1 in 700, reads on
  empty (147,220) and writes on full: `empty` and `full` equal to the model every clock (with the wrapper's
  `Cyclone III` and with `Cyclone V`), `q` equal on all 811,137 non-empty clocks; and against the DE10 netlist
  (`ahdl2v.py`, with Intel's `lpm_counter` and `altsyncram` for its counters and RAM) `empty`, `full` and `q` every
  clock, `q` while empty included, except 41,166 clocks where that RAM's DONT_CARE collision makes the netlist's q X.
  8,581,108 compares, 0 mismatches.
- dcfifo: `msu_fifo` and the model, each driven as `msu_audio.v` does (256-word sectors while `wrusedw < 768`, reads
  gated by empty) and with full-pressure phases and `aclr` pulses: 10^6 words read from `msu_fifo` in write order
  (3,793,323 clocks), the model likewise; both hold 1024 words at most. Flags are not compared clock for clock
  (spec: latency need not match).
- The benches catch faults: a 7-stage divider, a changed division-by-zero remainder, the numerator negated instead of
  complemented, `wait_state` removed, `low_addressa` not cleared by `sclr`, `full` one word early, `aclr` unwired, and
  SA1MULT unsigned each FAIL (run on scratch copies, 2x10^4 vectors).
- `lint-a5.sh --strict --allow-missing`: nothing for these files (the .vhd is not read by lint). GHDL analyses the
  .vhd (`--std=08` and `93c`). `tb/de25/snes_de10_same.sh` PASS (no shared file touched).

**Deviations.**
- The task line names `altdpram`; the spec assigns it to T08 (F8). Not duplicated here.
- 5.3 asks `scfifo` to match Intel's model "every flag and output". It does, except `q` while the FIFO is empty:
  the model holds its last shown word there, while the DE10 netlist shows the RAM word at its held read address (the
  next slot to be written, or slot 0 after `sclr`). The replacement follows the netlist, the DE10's actual hardware,
  and the bench proves it against that netlist. `SPC7110.vhd` leaves `empty` unconnected and reads on `DEC_IN_RD`
  alone, so q while empty may be observable to the decoder.
- `msu_fifo` and `snes_fifo_a5` registers start at 0 (declaration values, module scope) and the FIFO RAM is
  initialised to 0, as the Cyclone V parts power up. The divider has no initial values; its outputs are X for the
  first 8 clocks in simulation (the DE10 array powers up to a fixed pattern; the core reads it only 40 clocks after
  a divisor write).
- The Intel models are Quartus Pro 26.3's, not Quartus 17's; the DE10 netlists are Quartus 17's.

Open: nothing for T10. T11's legality pass covers these files with the rest; T15's fit shows whether `snes_fifo_a5`'s
32x8 and 1024x32 RAMs infer (MLAB or M20K) without Info 276007.

## 2026-12-08 T08

Files: `de25/rtl/snes_ram_a5.vhd` (the entities of `rtl/bram.vhd`, `mlab.vhd`, `cx4cache.vhd`, dispatching on their
generics; `snes_a5_init` for the .mif ROMs), `de25/rtl/snes_ram_a5.sv` (inferred cores `snes_a5_sp`, `snes_a5_tdp`,
`snes_a5_lanes`, `snes_a5_mlab`, and T09's `snes_a5_rd2`, `snes_a5_x2`), `tb/de25/snes_ram.sh`, `snes_ram_tb.sv`,
`snes_ram_sites.py`; the mixed-port table in SPEC 5.3.

**Bench.** `tb/de25/snes_ram.sh <altera_mf.v>`: the site check, then GHDL 7.0-dev (oss-cad-suite) synthesises each DE25
entity at each site's generics to Verilog (the SV cores stay black boxes), an init RAM gets `$readmemh` of its .mif,
and Icarus 14 runs it against Intel's `altsyncram`/`altdpram` (Quartus Pro 26.3's `altera_mf.v`, from the image's
`/opt/altera/ip/altera/ethernet/eth_f/example_project/common/`, not committed) set up as the DE10's wrapper sets it.
Random traffic around a hot address set; same-port read-during-write every few clocks; the cores model the array's
own answer to a read of a word written that clock as X (`SNES_A5_RDW_X`), so only the bypass and forwarding logic can
make a compare pass. Cross-port collisions: compared against a shadow copy (old data) at OLD sites, skipped at
don't-care sites. 25 s on 12 jobs. Result, all PASS, 0 mismatches:

| form | cases (compares) | total |
|---|---|---|
| F1 | hoam 259,999, iram 259,999 | 519,998 |
| F1 with .mif | cx4rom 169,999, dspprog 169,999, dspdata 169,999 | 509,997 |
| F2 | vram 117,098, cgram 116,816, sprbuf 116,816, regram 118,427, brr 118,427, dspnram 118,585, uart 116,878 | 823,047 |
| F3 | aram 292,451, bsram 296,511 | 588,962 |
| F4 | oam 512,841 | 512,841 |
| F5 | chdata 519,998 | 519,998 |
| F8 | rangetbl 259,998, cx4cache 259,998 | 519,996 |

Mutations each caught (scratch copy): dropping either pending-write forward, swapping the lane order, dropping the
F1 or F2 new-data bypass, BSRAM without old data. `snes_ram_sites.py` maps 25 sites (20 shapes) and fails on an
unknown shape (checked by editing HOAM's generics in a copy) or a stale table row.

**Deviations.**
- 25 instance sites, not 19: the spec's count leaves out the second VRAM, DSPn DATA_RAMH, the three UART buffers
  (`miracle.sv`, `sni.sv`) and the two CX4 caches. All map to a form.
- "Explicit old-data form": Quartus Prime Pro has none on a true dual-port M20K (26.3 messages 16338, 23309, 23865:
  old-data mixed-port read-during-write is refused for TDP). The OLD sites use a don't-care array whose writes land one
  clock late, with forwarding of the pending writes (`snes_a5_tdp`, `OLD=1`). Costs a register stage of address and
  data per port and two comparators. Both ports writing one word in one clock: B lands (DE10: undefined).
- The .mif ROMs are a VHDL entity (`snes_a5_init`): the `ram_init_file` attribute takes the generic there; SV cannot
  attach it from a parameter. An address at or past `numwords` wraps
  (`mod`); the core never reads there.
- No `ramstyle` forces F1 into M20K; Quartus picks. `mlab`/`cx4cache` carry `ramstyle "MLAB, no_rw_check"`.
- `enable` and `cs` ports kept: `cs` low masks `q` to ones and gates the write (the DE10's), `enable` ignored (no site
  drives it; the DE10's `clocken0` is BYPASS on `spram`, NORMAL on `dpram_dif` but tied high).
- T09's F6/F7 cores and bench cases are in this commit: they share the files. Until T09 the site check fails on CX4
  DATA_RAM (no `clock2x`).

Open: whether Quartus Pro takes `ram_init_file` from a generic (T15's fit; retro25's megadrive does it on Quartus Pro
too, not checked here). The old-data choices rest on reading, not on a core simulation (SPEC 5.3 table).

## 2026-12-08 T09

Files: `rtl/bram.vhd` (`dpram_difclk` gains `clock2x : in std_logic := '0'`, unused), `rtl/chip/CX4/CX4.vhd` and
`CX4Map.vhd` (a defaulted `CLK2X` port, passed to DATA_RAM's `clock2x`), `rtl/main.v` (`CLK2X` input and
`.clk2x(CLK2X)` under `` `ifdef MISTER_DE25 ``), `tb/de25/snes_ram_ghdl.sh`. F6 (`snes_a5_rd2`) and F7 (`snes_a5_x2`)
and their bench cases came with T08's commit (shared files). `SNES.sv` does not drive `CLK2X` yet (T12: `CLK_VIDEO`).

**Acceptance.**
- F6/F7 against Intel's two-clock `altsyncram` (BIDIR_DUAL_PORT, `clock0 = not clock1`, as `bram.vhd` sets it), in
  `tb/de25/snes_ram.sh`, both `q_a` and `q_b` compared 2.5 ns after every rising and every falling edge of the 1x
  clock: gsucache 1,039,988 compares (port A never writes, as `GSU.vhd:622-624`; 36,554 clocks with both ports on
  one word); cx4ram 1,039,988 (158,487 clocks with a write, 59,256 with both ports on one word, 13,604 with both
  writing it). 0 mismatches. Same-port read-during-write on every write. Mutations caught: phase bit inverted, read
  enable dropped (F7), copy A on the wrong clock (F6).
- `tb/de25/snes_ram_ghdl.sh <altera_mf_components.vhd> <lpm_pack.vhd>` (Intel's VHDL packages from the 26.3 image,
  not committed): GHDL analyses 58 of the 60 VHDL files of `files.qip` and 50 of 52 of `de25/files_de25.qip`. The two
  left are `rtl/CPU.vhd` (`:569`, a `case` without `when others`, GHDL refuses, Quartus takes it) and `rtl/SNES.vhd`
  (needs CPU). `rtl/bram.vhd` is analysed unit by unit with `entity` added before `work.X` (it instantiates `work.X`
  before declaring X; Quartus takes that, GHDL does not).
- DE10 VHDL diff, by netlist (GHDL synth at ef6cd9e and now): CX4 differs by `input clock2x`, `input CLK2X` and
  `.clock2x(CLK2X)` only; `dpram_difclk` at GSU CACHE's shape by `input clock2x` only. GHDL synthesises neither
  `GSU.vhd` (`:1044`, an `else` in clocked code) nor `CX4Map.vhd` (`:137`, 23 bits ANDed with 24): CX4Map is checked as
  text (the port and its pass-through, nothing else). `tb/de25/snes_de10_same.sh`: PASSED, 16 checks (`rtl/main.v`
  differs only with `MISTER_DE25`).

Open: the half-cycle paths into F6/F7 are timed for the first time on the DE25 (T13's sdc); F6's two-clock read
(write on `CLK`, read on `not CLK`) relies on Quartus timing it as a simple dual-port M20K with two clocks (INFERRED).

## T11 legality pass (2026-12-08)

- Warning 16754 sites moved to module scope under `MISTER_DE25` (DE10 text kept under `ifndef`): `SNES.sv` rom_region, timeout, has_bootrom, last_rst, old_load/old_save/old_clearing (old_ack has no initial value, kept as a plain module reg), `rtl/hps_ext.v` cd_req and the five `*_old` regs, `rtl/savestate_ui.sv` alt. `timeout` (SNES.sv) was not in the spec's list but lint flagged it. `rtl/sdram.sv` was already clean (T04).
- Left for T12: `SNES.sv:105-106` (pald, pald2, state) go with the `pll_cfg` block; `lint-a5.sh --strict` still reports exactly those two. `snes_de10_same.sh` fails on `SNES.sv` at the port list (token 114: LED_USER vs the framework's emu ports), identical at HEAD; T12 owns it. hps_ext.v, savestate_ui.sv, main.v, sdram.sv pass.
- Checked T07-T10 products: strict lint reports nothing for de25/ files or the qip list; nets-before-use is covered by the lint file list (78 files). No iverilog/verilator on the host; the equivalence script ran in image de25-tb-iv:diffutils.

## 2026-12-08 T05

MemTest_MiSTer branch `de25-memtest-snesctl` (from 310bba1), commit fad0bdf, not pushed: `rtl/sdram_snes.sv` (this
branch's `rtl/sdram.sv` at d22e43c verbatim, module renamed, a two-line header), `rtl/tester_snes.sv`, `memtest.sv`,
`memtest_DE25.qsf` (`MEMTEST_SNESCTL=1`), `de25/core_mhz` (3.2's line), `de25/files_de25.qip`. Simulation in
`/mnt/source/de25-bench/snesctl-tester/` (SIM.md, `run_all.sh`, about 75 s).

Acceptance: phases A-D clean at model phases 180, 208, 225 and 270 degrees (3 loops, scaled sizes); flagged: an
injected 1-clock tRCD, a stuck DQ bit, starved rows (D's 16 s pause only), and the model phase below (4000 ps) and
above (11500 ps) its window. Also: a tRRD fault in the model fails B alone, and the late-ch1 arm clears it.
`verilator --lint-only -Wall` clean for the tester (TW 14 and 23); `de25/tools/lint-a5.sh --strict`: PASS, nothing in
the new files.

Deviations:
- Worktree `/mnt/source/MemTest_MiSTer-snesctl` (the workflow's path), not 2.5's `/mnt/source/wt-memtest-snesctl`.
- Also touched: `de25/rtl/pll.sv` (four outputs under `MEMTEST_SNESCTL`), `memtest_DE25.sdc` (comment), `README.md`.
- Download GAP g = a write every g `clk_sys`, as T04's bench. ch1's 16 MB is filled with word writes (16-bit DQM);
  byte writes come in B and C.
- B pairs every 4 `clk_sys` (the core's ch1 minimum is 8), and each read+read pair opens a new row in both banks
  (a ch1 read of another row between write and read-back): with the read-back alone the tRRD pair reopened the row
  just written, and a dropped ACTIVE went unseen.
- D's window refresh: one re-read per 8 `clk_sys`, 5 a line (S-CPU refresh as 8-MCLK cycles on a ROM address), an
  assumption until T18 measures. The count is of refresh-making requests, not of pin commands (observing the pins
  would keep the SDRAM output registers out of the I/O cells); in simulation it equals the chip's REFRESH count.
- The injected tRCD is a model fault (an ACTIVE that takes effect a clock late), not a controller mutation.
- Display: the failed field is D's flags, the refreshes per 64 ms (BCD) and A-C bad bytes (3 hex digits).

Open: no EMRS is tried (T04's finding stands). D's 16 s pause makes a loop about 24 s; A-C get about 40 % of a
10-minute run.

## 2026-12-08 T12

`SNES.sv` under `MISTER_DE25` (DE10 text under `` `ifndef ``/`` `else ``): `pll` with four outputs (`outclk_3` =
`clk_ph`) and no `pll_cfg`; `sdram` `.clk_ph(clk_ph)` and `.init(sdram_init)` (`sdram_init_sr`, two `clk_mem` flops
on `!clock_locked`, as NES); `main` `.CLK2X(CLK_VIDEO)`; `CONF_STR` field 1 `"SNES;", `SYS_LW_CAPS
"SS3F800000:100000;"` (no `UART31250,MIDI`), the `P2O8` SNAC and `P2oB` Miracle Piano lines left out; `raw_serial`
(status[8]) and `piano` (status[43]) tied 0, the rumble mute on status[8] dropped; `sni` held in reset; `ddram`'s
unused write channel (`wraddr`, `din`, `we_req`) tied 0. Phase-1 tiers are the qsf's macros (T07); `SNES.sv` needs
nothing more for them (hps_io takes `SYS_LW_CAPS` and the 384-bit `HPS_BUS`).

**Acceptance.**
- `tb/de25/snes_de10_same.sh`: PASSED, 27 checks (SNES.sv: the base's token stream under 4 macro sets, differs with
  `MISTER_DE25`). Preprocessed with the qsf's macros, field 1 reads `"SNES;", "AXI:40000:80000:LW,",
  "SS3F800000:100000;"`.
- `tb/de25/snes_fio.sh` (new): `tb/fio_tb.sv` under a new `FIO_TB_SNES` macro, `FIO_TB_WIDE=1`,
  `FIO_TB_SYS_HP_PS=23280`, `FIO_TB_GAP` 4 and 6, plain and `LW_TB_CDC`, seeds 1 and 2: **8 runs PASSED** (47 checks
  plain, 45 cdc; 3 minutes). Each core is SNES.sv's download path as the DE25 build reads it (the script extracts
  the download decode, the `RESET_N` block and `mem_fill_addr` .. the `sdram` instance from SNES.sv, preprocessed with
  `MISTER_DE25`), `rtl/sdram.sv`'s DE25 form and T04's chip model at 6747 ps. Three windows: a cart download (index
  1, about 3,700 words, 120 bursts), the WRAM clear after it, a savestate-handler download (index 0x40), a cart
  download (index 0, 200 bursts). Every word written is in the chip at `ioctl_addr - 512` (or `FF:addr`), also after
  the clear; download writes issued = words (7,892 / 8,144 per seed); chip: tRCD, tRP, tRC, tRFC, tRRD 0, no command
  to a closed bank. **Shortest REFRESH -> ACTIVE 139.68 ns (12 clk_mem) at both GAPs on the mailbox stack, REFRESH ->
  REFRESH 186.24 ns**: over T03's tRFC of 80 ns. 236-269 idle refreshes and 7-17 writes held over one per run (the
  3ac236a hold path). Mutation: `dl_wr` without `dl_wr_pend` FAILS (4 words lost in S1).
- The framework's own arm-D shapes (g4w1, g7w0, g4w1 cdc) still PASS with the edited `tb/fio_tb.sv`.

**Deviations.**
- The bench needs Icarus 12 (container `de25-tb-iv:local`): oss-cad-suite's Icarus 14 (20260301 devel) cannot
  elaborate `sys/hps_io.sv` ("Unable to bind parameter VD"), so the framework's arm D fails to compile with it too.
  `-E` and the sed rewrites run on the host.
- `tb/fio_tb.sv` (a framework file) gains `FIO_TB_SNES` branches only: stack B's frames released one at a time with
  gaps of 0, 40-90 or 200 `clk_sys` (to reach the 64-cycle idle refresh), stack A's stores kept four frames ahead of
  the lane (the SNES windows outgrow its store, which drops whole frames), MAXF 2048, the SNES sequence and checks.
  Without the macro its text is the framework's. The core has no `ioctl_wait`, so the framework's wait tests (F1
  waits, F2 overrun) are not run under the macro.
- The bench's hps_io is built as arm D builds it (`MISTER_OCRAM_OSD`, the player beside the LW lane), not with
  `MISTER_OCRAM_FIO`, which stops hps_io when the lane is also built (run.sh's note).
- Bench-only text changes: `reg [1:0] div` in the RESET_N block gets `= 2'd0` (X forever in simulation otherwise);
  `old_downloading` is one line copied from SNES.sv's save block; ROM, WRAM and SNI requests are tied idle and
  `reset` is held, so between windows the controller sees RESET_REFRESH.
- `tb/de25/snes_de10_same.sh` (T02's) put the base's `sys/` beside the base files, so SNES.sv's `include
  "sys/emu_ports.vh"` differed by the framework's new ports and the check could never pass for SNES.sv. Both sides
  now read this tree's `sys/` (sys/ equivalence is `tb/offstate.sh`'s).
- SPEC 4.2 counts REFRESH -> next ACTIVE as 8 clocks at GAP 4 and 16 at GAP 6; the bench's shortest is 12 at both
  (the idle refresh and the held write set it). Not a failure: both are over tRFC.

Open: `raw_serial` is used before its declaration in SNES.sv (DE10 text, `JOYSTICK1(...)` of `port1`/`port2`); T11
did not move it; Quartus Pro may reject it (T15).

## 2026-12-08 T13

`SNES_DE25.sdc` (listed by `de25/files_de25.qip` since T07), per SPEC 5.4 and T14a's lists:
- Clocks `*|emu|pll|pll_core|de25_pll_core_outclk0..3` fetched one by one; a critical warning names any that is
  missing. Every register collection the file constrains likewise warns when empty, and its constraint is skipped.
- **No exception on the SDRAM request or the ch0 return** (S-A): no `set_max_delay`, no multicycle. T14b's launch
  list, if fit 1 needs it, adds per-source exceptions later.
- ch1 return: `-start -setup 2` / `-hold 1` from `*|emu|sdram|dout_buf[1][*]` and `*|emu|sdram|word[1]` to clk_sys
  (T14a: no WRAM_Q user before M16). **No multicycle reaches a dout0 source**: dout0 reads `rbuf`, `data_read0_new`,
  `dout_buf[0]`, `word[0]` and `addr0` only (`rtl/sdram.sv` dout_temp_0/dout0); checked with a stub netlist that the
  ch1 patterns match neither `dout_buf[0][*]` nor `word[0]`.
- CX4 DATA_RAM (F7): `-end -setup 2` / `-hold 1` from the clk_sys clock to `sb`, `fb[*]`, `qb_raw[*]` of
  `snes_a5_x2` (they load only on the CLK_VIDEO edges that are clk_sys rising edges), with `t` (the rise detector,
  needed at the very next edge) put back to 1 by a node-level exception. The RAM blocks' own address and data
  inputs keep one CLK_VIDEO period (23.28 ns): they take port A on the other edge, so they cannot be relaxed by name.
- F1 on `not CLK` (CX4 DATA_ROM) and F6 (GSU CACHE copy A): no constraint; Quartus times the inverted clock as
  clk_sys's falling edge, half a clk_sys (23.28 ns).
- False paths as SNES.sdc: `sdram_download_*` -> `main`, `en216p`; and to `sdram_init_sr[0]`.
- Not cut: SNI's 19 return/handshake bits (the unit is held in reset on DE25, so its registers are static; left timed).

**Acceptance.** 5.4's rows: as above. "No multicycle reaches a dout0 source": by construction and the stub run.
"Every collection non-empty in fit 1's log": **not run** (no build in this task). The file was run through
Quartus Pro 26.3's `tclsh` (container `de25/quartus-pro:26.3.0.114-agilex5`, no compile) with stub `get_clocks`,
`get_registers` and exception commands over a hand-made netlist: it parses, and each pattern selects the intended
names (brackets literal, as Quartus matches them).

**Deviations.** The F7 multicycle covers only the fabric registers of port B, not the M20K inputs (5.4 says "F7's
port B side"); if fit 1 fails on CX4 DATA_RAM's address paths, R7's remedy applies. The `-from` clock / `-from`
node precedence (node wins) is Quartus's documented order, not yet seen in a report.

Open: whether Quartus Pro keeps the names `dout_buf[1][*]`, `word[1]`, `gCx4.ram|sb` after synthesis (fit 1's
critical warnings will say); the request and ch0 return paths are unconstrained beyond one clk_mem by design.

## 2026-12-08 T06 (builds only)

Seven tester builds of MemTest `de25-memtest-snesctl` fad0bdf, one per phase of 2.5's first seven (4365, 5820,
6747, 7275, 8003, 8730, 9458 ps), worktrees `/mnt/source/wt-memtest-snes-ph<ps>` (`de25/core_mhz` changed only,
uncommitted). All rc 0, timing met, HPS IO hash DF9589F2..., every SDRAM pin's registers in the I/O cell, post-fit
lint-a5 PASS; the fitter applied 6746 ps for 6747 (one step), the others as asked. rbf, json, reports in
`/mnt/source/de25-bench/snes-sweep/` (RESULTS.md goes to `snesctl-sweep-<date>/` after the board run), with a
README of the board steps (phases 10 minutes each, outward builds, the pass rule, phase B, the warm soak, phase D).

Not done: no board run (the owner's), so no L, U or chosen phase; the up-to-four outward builds wait for the
board's results. Deviation: MemTest's `de25/tools/build.sh` has no build-slot lock; each build ran inside
`/mnt/source/de25-bench/snes-slot-build.sh`, which takes the same flock slots (DE25_BUILD_SLOTS default 2).

## 2026-12-08 Wave-1 review and summary

Reviewed: every commit after 67ba519 (bd83fb3 .. 98e615c), MemTest `de25-memtest-snesctl` fad0bdf. Fixes: fd40eea.

**Re-run here, all PASS** (oss-cad-suite; Intel models from the 26.3 image, not committed):
- `snes_de10_same.sh` 39 checks after the fixes (27 before); `lint-a5.sh --strict --allow-missing` PASS.
- `snes_sdram.sh`: (b) 13,861,156 clk_mem edges, 0 differences; (d) tRRD 18,820 pairs at 11.64 ns, 252,868 of 252,868
  auto-precharges before tRAS without lockout; (e)-(g) 0 differences, late ch1 and S-A2 tRRD 0.
- `snes_ram.sh` 25 sites, 20 cases, 0 mismatches; `snes_ram_ghdl.sh` DE10 netlists differ by `CLK2X` only.
- `snes_mf.sh` (10^6 a case, DE10 netlists too): 0 mismatches. `snes_xing.sh`: port identical over 791,986 clk_mem;
  SA-1 3,672 and S-CPU 3,600 stale latches with dout0 2 clk_mem late, none at 1.
- `snes_fio.sh` 8 of 8 (shortest REFRESH -> ACTIVE 139.68 ns), before and after the fixes.
- MemTest `snesctl-tester/run_all.sh`: clean at 180, 208, 225, 270 degrees; every injected fault flagged; trrd
  fails B only and late ch1 clears it.

**Defects fixed (fd40eea), all under `MISTER_DE25`.** Found with slang 10 (oss-cad-suite), which the wave did not run.
- 93 nets that a port list connects before the DE10 text declares them (87 in `SNES.sv`: `ROM_ADDR`, `BSRAM_Q`,
  the video, joypad, MSU and savestate nets; 6 `SS_*` in `rtl/main.v`). Quartus Prime Pro makes each a 1-bit
  implicit net (16746, `docs/DE25.md` site N). Now declared above the first instance; `raw_serial` too.
- Procedural writes to nets (Quartus Prime Pro refuses them, site J): `SNES.sv`'s SNAC `always_comb` (USER_OUT,
  JOY1_DI, JOY2_DI, JOY2_P6_DI) becomes its no-SNAC branch as assigns; `reg` for `cheatcodes.sv` genie_ovr,
  genie_data, dup_index, found_dup, `lightgun.sv` PORT_P6, `savestates.sv` rom_addr, `MSU.sv` track_request.
- `rtl/main.v` connects VHDL ports named `do`, a SystemVerilog keyword, and the qsf reads `.v` as SystemVerilog-2005:
  `files_de25.qip` gives it `-hdl_version VERILOG_2001`, as the DE10 reads it (main.v has no SV syntax). Unproven until
  fit 1; fallback `.\do (DO)` under `MISTER_DE25`.
- `tb/de25/snes_fio.sh` follows the moved declarations; it and `snes_sdram.sh` are now executable; sdc and qsf
  comment blocks cut to two lines.

**Open, for the owner before fit 1.**
1. **RAM form F2/F3/F4 with old data (`snes_a5_tdp` `OLD=1`) is not a legal M20K shape as written (INFERRED).** Its
   deferred writes go to `pa_addr`/`pb_addr` while the same ports read `addr_a`/`addr_b`: four addresses on one array.
   The framework and PSX use one address per port. Quartus Pro will most likely build it from registers (Info
   276007) or fail. Sites: BSRAM (128 M20K), OAM, DSP REGRAM, BRR_BUF, DSPn DATA_RAML/H. Not changed here: the choice
   needs a synthesis run. Options: `OLD=0` (the DE10 megafunctions' own DONT_CARE) for BSRAM and REGRAM, where T08
   shows the collision is harmless; a read-then-write TDP on the 2x clock for the other sites.
2. `rtl/CPU.vhd:569` (`case` without `others`): GHDL refuses it; whether Quartus Pro takes it is unknown. Appendix C
   allows no further DE10 VHDL edit, so a refusal at fit 1 needs the owner (one netlist-neutral line).
3. 16749 forward references (expressions, parameters) remain, as in NES's and PSX's fits.
4. Carried from the task notes: tRRD 0.36 ns short of the sheet; tRAS lockout unknown; no EMRS; a REFRESH can fall
   inside tRP after a paired WRAM write; S-A2's spacing rule fails (SA-1, GSU), so R14's remedy is S-B or S-A';
   CX4 with WS1 < 2 unresolved; `ram_init_file` from a generic, F6's two-clock read and the sdc's names wait for fit 1.
5. Search for the forbidden names: `rtl/chip/GSU/GSU.vhd:852` "--Resisters" is upstream DE10 text (c61bfd4), left.

**Done:** T00-T05, T07-T14a; T06 builds (7). **Failed:** none. **Owed:** T06 board run, T15 onward.
**Builds needing approval:** T06's outward phases (up to 4, after the board run); T15 fit 1 (1, a second seed if
timing misses); T15b (1-2, only if fit 1 fails); T16 0-3, T17 1, T18 1, T19 2-3, T20 1, T21 1.
**Board runs owed:** T06 (`/mnt/source/de25-bench/snes-sweep/README.md`): the seven rbfs, 10 minutes each, L and U,
the warm soak; then T16-T21 per 7.2.
