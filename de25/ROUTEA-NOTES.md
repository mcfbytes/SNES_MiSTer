# SNES on the DE25: restart on the route-A framework (2026-12-18)

Wave 1 ended at 17e4b3a (de25/WAVE1-NOTES.md) on Template de25-framework 8b290c9. This restart moves the port to
de25-framework-routea 89fc960 (`/mnt/source/wt-de25-fw-routea`) and checks the spec against route A
(docs/DE25-VIDEO-INTERFACE.md, which overrides the other DE25 documents on clocks).

## Framework sync (T02's method)

- `sys/` wholesale; `de25/` less this core's `core_mhz`, `files_de25.qip`, `rtl/pll.sv`; `docs/DE25*.md`,
  `LW_BRIDGE.md`, `OCRAM_MAILBOX.md`; `tb/`. Index blobs equal the framework's except the core files, the
  24 `sys/` files kept with LF endings (as in 8b290c9's sync), and `tb/fio_tb.sv`, whose `FIO_TB_SNES` arm stays (the
  framework has not changed that file since 8b290c9).
- `de25/sdc_disposition` is new and per core (port-check.py reads it): `SNES.sdc|ported as SNES_DE25.sdc`. A
  later sync must leave it out, like the three core files.
- `sys/emu_ports.vh`: `CLK_50M` is BF23; `MISTER_DE25_CASC` is refused; `MISTER_DE25_UP` adds `PLL_UPCLK` and
  `PLL_UPLOCKED`. SNES uses neither, and `SNES.sv` includes the file (port-check (b)).
- SHELL_CAPS with this qsf's macros: bits 0-4, 7 (pixel-clock page) and 8 (Si5332) = 0x19F, the value the Menu
  reports and U-Boot accepts since it checks bits 0-4 only.
- `tb/de25/snes_de10_same.sh` is rebuilt from the framework's new `de10_same.sh` (Rule B, code-keyed control) with
  its own empty allowlist. The old wrapper's docker re-exec ran the framework's script; fixed.
- New build checks: `port-check.py --pre` (SDC disposition, emu ports, PLL paths) passes; `--post` and lint-a5's
  (P) and (T) after a fit run in `build.sh`. `lint-a5.sh --strict --allow-missing` passes. This tree has no
  `de25/baseline/`: `de25/tools/fetch-baseline.sh` must run before the first build.

## Route A against the spec

Still holds:
- The core's `pll`: one IOPLL at `IOPLL_X63_Y0_N91` on `CLK_50M`, `de25/core_mhz` unchanged (M 189, N 5,
  C 22/44/88/22, +0.13 ppm; `pll-search.py` at 89fc960 agrees, and `--up` finds nothing closer). SDRAM_CLK is
  outclk3 at 6747 ps, the T06 start value. No core clock comes from `pll_pix` or V16, so the core is as accurate as
  before and no less than on the DE10.
- No run-time retune of the core's clocks; PAL is a second image (3.3).

Changed, and updated:
- `CLK_50M` is BF23, never trimmed (spec header, D5, 3.2, 7.2 step 1).
- PLL sites (`SNES_DE25.qsf`): `pll_pix` at `IOPLL_X106_Y53_N346` (V16's site, lint-a5 (P) requires it);
  `pll_ddr` at `IOPLL_X121_Y6_N846` in bank 6F, as NES (b3526aa), not the Template's `IOPLL_X121_Y31_N846` beside
  the SDRAM pads; `pll_audio` `IOPLL_X63_Y0_N0` unchanged. `MISTER_DE25_SI5332=1` added.
- PAL (3.3): the `pll_pix` cascade option is refused on route A. Its route-A form is `de25/core_up: 56 1 169 149
  1 29 58 116 29@6818ps`, +0.054 ppm against the DE10's PAL clocks (vs -75.56 ppm for the chosen single PLL). Not
  adopted: it needs a fifth PLL and moves `pll_audio` to an HVIO site, which collides with this core's `pll_ddr`
  choice. T19 and the owner decide.
- `vsync_adjust` returns (D10, 3.3 HDMI, 3.4): `pll_pix` per mode, `vsync_adjust=2` by the V16 trim; the trim
  moves the pixel clock only.

## Benches (oss-cad-suite; Intel models from `/mnt/source/scratch-snes-t08/intel`, not committed)

| bench | result |
|---|---|
| `tb/de25/snes_de10_same.sh` (base ef6cd9e, docker de25-tb-iv:diffutils) | PASSED, 39 checks, 0 deltas |
| `tb/de25/snes_fio.sh` (the sync's shared files: hps_io, OCRAM, lw_*) | PASS, 8 of 8 runs; REFRESH->ACTIVE 139.68 ns; model violations 0 |
| `tb/de25/snes_sdram.sh` | PASS: (b) 13,861,156 clk_mem edges, 0 differences; (d) tRRD 18,820 at 11.64 ns, as wave 1; (e)-(g) 0 differences |
| `tb/de25/snes_ram.sh`, `snes_ram_ghdl.sh` | PASS 20 cases; DE10 netlists differ by `CLK2X` only |
| `tb/de25/snes_mf.sh` (10^6 a case) | PASS (altsyncram, scfifo, dcfifo, divider netlists; DE10 netlists too) |
| `tb/de25/snes_xing.sh` | port identical over 791,986 clk_mem; stale latches as wave 1 (S-CPU 3,600, SA-1 3,672 at 2 clk_mem) |
| `tb/de25/static.sh` | PASS, 9,276 checks |
| framework `tb/static.sh` (clone of 89fc960 + this `sys/`, `tb/`) | 10,632 checks, 1 failure: `docs/LW_BRIDGE.md:998` wording; the framework at 89fc960 fails it alike |
| framework `tb/offstate.sh` (same clone) | PASSED, 1,686 checks |
| framework `tb/de25/de10_same.sh` (same clone) | PASSED, 404 checks, 69 allowlisted deltas |

## T06 testers: reuse

The seven `MTSNES_<ps>_20261208` images (`/mnt/source/de25-bench/snes-sweep`, MemTest `de25-memtest-snesctl`
fad0bdf on framework 8b290c9) stay valid:
- Main v0.7.7 runs shells without the pixel-clock page (SHELL_CAPS 0x1F); U-Boot's caps check applies only to
  `menu.rbf` at boot. Shell version 2 and LW map generation 1 are unchanged at 89fc960; the HPS IO hash
  (DF9589F2...) is the route-A NES and Menu builds' too.
- The swept quantity is SDRAM_CLK's phase against `clk_mem`, two outputs of one IOPLL at the same site as this
  core's; the reference pin does not enter it. Their `pll_ddr` (`IOPLL_X106_Y53_N346`) is not beside the SDRAM pads,
  as this core's `IOPLL_X121_Y6_N846` is not.
- One care: in these shells every PLL, the core's included, runs from V16, and they do not walk back a Si5332
  trim. Load them from a Menu at nominal (after a power-on), not straight after a core that ran `vsync_adjust=2`.
  Any leftover trim is under 2,036 ppm: under 25 ps at 11.64 ns, less than one 66 ps phase step.
- The outward builds (if any) stay on fad0bdf, in the `wt-memtest-snes-ph<ps>` form, so the sweep has one shell.

## Builds to queue (none run here)

1. T06 board run first, on the seven existing images (`/mnt/source/de25-bench/snes-sweep/README.md`). Outward
   builds only after it, up to four, in `wt-memtest-snes-ph<ps>` worktrees at fad0bdf, revision `memtest_DE25`.
2. T15 fit 1: `/mnt/source/SNES_MiSTer-de25`, branch `de25-snes`, revision `SNES_DE25`, through run-queue.sh
   (`/mnt/source/SNES_MiSTer-de25:SNES_DE25:snes-fit1`), after `de25/tools/fetch-baseline.sh`. The spec gates it on
   T06; only `de25/core_mhz`'s phase depends on T06, so a fit at 6747 ps can run first to find fit and legality
   problems (wave 1's open items 1-3), and a refit takes T06's phase.

## Fits 1 and 2

- Fit 1 (26,263 ALMs) swept every coprocessor: `cart_download` and seven other nets used before their declaration
  had no driver in Quartus Prime Pro (Warning 16788). 5a30229 declares them first under `MISTER_DE25`.
- Fit 2 (40,885 ALMs, 87 %, 288 RAM blocks) failed one transfer, `clk_mem` to `clk_sys`: 75 endpoints, worst
  -1.110 ns (Slow fix4a 0C), every one from `sdram|rbuf[15]` or `rbuf[1]` through the `dout_temp_0` bypass into the
  S-CPU's and SA-1's 65C816 (PCr, P, A, X, Y, T); data 11.4-12.6 ns. `rbuf` is the DQ pins' input register: its
  clock-to-output and the crossing into the fabric cost 4.6 ns. The same logic from `dout_buf[0]` and
  `data_read0_new` passes with +2.76 ns.

### Ruling: `rbuf` to `clk_sys` gets two `clk_mem` (SNES_DE25.sdc)

- Every rd0 and rd1 rises on a `clk_sys` rising edge (SDRAM-AUDIT section 2), so `st_num` reaches 2 only at M2,
  `data_read` is high M5-M6, and `data_read0_new` (the bypass select) only M6-M7. No `clk_sys` edge of either
  polarity lies inside M6-M7; at M8 the select is 0 and an M8 sampler reads `dout_buf[0]` (loaded at M7). So in
  normal operation no `clk_sys` register reads `rbuf` at all. SNI, the third source of `st_num` 1, is held in reset
  on this board (`SNES.sv`: `.reset(1'b1)`).
- Bench: a probe on `tb/de25/snes_sdram_tb.sv` arm (d)'s build (DE25 text, PH 6747, 300,437 requests including 31
  downloads and 15 clears) counted the select high at 0 `clk_sys` rising edges; it was high only in one fixed
  `clk_mem` phase (a second run of 100,144 requests).
- The exception, by reading: `sdram_download_en` is a `clk_mem` register, so rd0's mux switches one `clk_mem` after
  the `clk_sys` edge that ends a download. A ROM read whose strobe rises on that edge is taken one `clk_mem` late, and
  an M8 consumer (SA-1, CPU Turbo, SuperFX Turbo) then reads `rbuf` through the bypass in one `clk_mem`. At a cart
  download's end the CPU is held in reset (`RESET_N` returns only at `HVCNT_ATZERO` after `clearing_ram`); at an
  ssbin (index 0x40) download's end the core runs, but it has read only stale ROM data for the whole download. The
  DE10 has this case alike, and its SNES.sdc (`set_max_delay 23` from `emu|sdram|*` to `emu|main|*`) gives it two
  clocks; this multicycle matches it, and only on `rbuf`.
- Not chosen: registering rd0's mux select on `clk_sys` (closes the case, but moves the download boundary by a
  `clk_mem` from the DE10's), and placement (1.1 ns short against 4.6 ns of fixed I/O cost).

## Fit 3 on the board: DSP-1 missing (Super Mario Kart hangs)

- `DSP_LHRomMap`'s generic `USE_DSPn` is a VHDL `std_logic`. Quartus Prime Pro maps the Verilog value from main.v to
  it by enumeration position ('U' 0, 'X' 1, '0' 2, '1' 3), so `1'b1` arrived as 'X' (syn.rpt's parameter table:
  `USE_DSPn ; X`). `DSPn_BLOCK` was not generated: no DSPn instance and no PROG_ROM/DATA_ROM in the RAM summary.
- Shown on a three-instance Pro test design (A5EB013BB23BE4SCS): `#(.G(1'b1))` gives 'X'; `#(.G(P ? 3 : 2))` gives
  '1' and '0'; the default gives '1'. main.v now passes `USE_DSPn ? 3 : 2` under `MISTER_DE25`. It is the core's only
  std_logic generic set from Verilog.
- The other init-file ROMs were built: CX4 `DATA_ROM` (drom.mif, 434 ALUTs) and BS-X `CH_DATA` (bsx121-124.mif, two
  copies, 79 and 84 ALUTs), both as logic.

# Framework sync to 152b982 (2026-12-23)

From the released tag de25-snes-20261218 (7ed91c4, framework 89fc960) to Template de25-framework-ddr 152b982. No core RTL,
clock, qsf macro, SDC, qip or PLL site changes.

- Taken: `sys/`, `de25/`, `docs/`, `tb/`. Kept: `de25/core_mhz`, `files_de25.qip`, `rtl/pll.sv`, `sdc_disposition` and
  `tb/fio_tb.sv`. The 25 stock `sys/` files the Template has with CRLF stay LF here; their text is the Template's.
- Preprocessed with this qsf's macros, every `sys/` file reads the framework's tokens. Against 7ed91c4 only two files
  that the build already read change:
  - `sys/hps_ocram_master.sv` (4145d9c): while the EVT line or the download ring's mark line is up, a waiting record store
    or `C_BIND` store gets a turn between the back-to-back re-reads. This build has both lines (`MISTER_OCRAM_FIO`).
  - `sys/mt32pi.sv` (cc54e6b): listed in `sys.qip`, instantiated nowhere in this core, so no logic.
- New and off here: `ddr_ll`, `de25_axi_join`, the WORDS block, `MISTER_DE25_DDRAM2*`, `MISTER_OCRAM_FIO_SELS`,
  `MISTER_LW_KBM_CODES`, the video cascade and the third video rate. The DE10 text of `sys/` is unchanged.
- `tb/de25/snes_de10_same.sh` takes the framework's fix for a build's leftover `build_id.v`.

Lessons of the later ports, checked against this core:

- SDRAM (NES tRCD, N64 precharge): each ACTIVE has one READ or WRITE with auto precharge, two clocks later, so neither
  fault can occur. `snes_fio.sh`'s chip model counts 0 violations. The 1-clock tRRD (SPEC 2.3) is as released.
- Signed integers on `NATURAL` operands (PSX): read by grep, not by the GHDL pass. No `to_integer` takes a `signed`
  value, and the only subtracted shift counts (`SPC7110_DEC.vhd`, `8 - SHIFT_POS`) are 1 to 8. No site.
- `std_logic` generics from Verilog: `USE_DSPn` only, already passed as 3 or 2.
- Nets used before their declaration: the release's synthesis report has no Warning 16788 outside the allowlist. Its five
  16746s (`V224_MODE`, `LG_DO`, `LG_TARGET`, `JOY2_DI`, `ss_status`) carry no initial value, and no width warning
  (24541) names `LG_DO`, `LG_TARGET` or `JOY2_DI` at the ports that drive them, so they kept their widths.

# Upstream merge to 03fd652 (2026-12-24)

A merge of MiSTer-devel/SNES_MiSTer 03fd652 (base c61bfd4). 3ac236a was here as a cherry-pick (ef6cd9e). New: c2b4bae, cd7fd14
(CX4), bdcd33c (Audio Clock), 4c2b746, 3301e52, 6c1177d (PPU), 03fd652 (RDIO). One conflict, `SNES.sv`'s `old_clearing`
declaration, kept under `ifndef MISTER_DE25`. No file was added or renamed upstream, so `files_de25.qip`, `SNES_DE25.sdc`,
`sdc_disposition` and `fwdref16788.allow` stay. `snes_de10_same.sh`'s base is 03fd652 now.

## What it means on this board

- **Audio Clock.** "Real" runs the S-DSP at 32,070 Hz (4.10496 MHz / 128), "Typical" at 32,000 Hz. Both are a fractional clock
  enable from `clk_sys` (`CEGen.vhd`), not a PLL setting. `clk_sys` comes from BF23, +0.13 ppm, and the V16 trim moves the
  pixel clock only, so both options are right on the DE25, whatever `vsync_adjust` is. Nothing is guarded. A PAL cart in the
  NTSC image still runs 0.92 % fast in either setting, with the console's own CPU to APU ratio.
- **A saved setting changes meaning.** bdcd33c swaps the two values of `status[30]` with no version in `CONF_STR`. A saved 0 was
  Typical and is Real; a saved 1 was Real and is Typical. The DE10 has the same.
- **CX4.** The ROM DMA to the CX4's RAM latches one CX4 clock sooner: SDRAM-AUDIT.md section 5.
- **Download refresh (3ac236a).** `tb/de25/snes_refresh.sh` runs `SNES.sv`'s own text from power-up to the end of the reset, in
  both builds, with the whole 24.4 ms clear. In the download a REFRESH comes at least every 3.2 us. In the clear there is
  none, despite the commit's title; the oldest row is 27.5 ms old when it is renewed, against 64 ms. At GAP 4 a word is lost
  when a write lands on the clock after an idle refresh's request and the next comes 4 clocks later. This build uses GAP 6.
- **tRCD.** `rtl/sdram.sv` is not in the merge: still ACTIVE to READ or WRITE in 2 clocks (23.28 ns) for every access.
- **Quartus Prime Pro.** Read against docs/DE25-PORTING-LESSONS.md section 2: no new Verilog net, no `case` without `others`, no
  unequal widths, no RAM change, and no signed or negative integer on a `NATURAL` operand in the new VHDL.

## Size

- By GHDL and yosys (6-input LUTs, before and after): PPU 6,647 to 6,662, S-CPU 6,431 to 6,429, CX4 7,467 to 7,456. That is no
  net change; expect the fit within the usual noise of a refit around 45,647 of 46,800 ALMs (the 152b982 build).
- That build's worst setup slack, +0.019 ns, is on `hdmi_tx_clk`, the shell's HDMI output pins. The release build has the
  same figure. The core's own clocks had +0.488 ns (`clk_mem`) and +1.032 ns (`clk_sys`).

# Savestates and MSU-1 data (2026-12-24)

Marks: SIM (simulated here), READ (read in the source), EST (estimate), OPEN.

## The fault

`src/savestates.asm` moves the state by the console's own DMA, a byte every 8 `clk_sys`, so 8 bytes every 2.98 us, and nothing
can hold the DMA. Only a load's first word is waited for: the handler polls the status bit once, before the first byte (READ).
`rtl/ddram.sv` reads one word ahead, and looks at `rom_we`, which lasts one `clk_sys` (46.6 ns), only when the DDR port is free.
The DE10 text through the framework's `ddr_axi4`, the port stopping now and then (SIM, `tb/de25/snes_ddram.sh`):

| The port's stops | Save, wrong bytes of 49,143 | Load, of 49,143 | MSU-1 data, of 24,909 |
|---|---|---|---|
| up to 2.5 us | 0 | 0 | 0 |
| 3.4 us | 0 | 204 | 0 |
| 5 us | 0 | 784 | 0 |
| 10 us | 0 | 3,711 | 17,108 |
| 15 us | 0 | 5,711 | 17,132 |
| 20 us | 958 | 7,785 | 17,133 |
| 28.5 us | 4,449 | 10,490 | 17,082 |

- **Loads** break first, at a stop of about 3 us. **Saves** hold out longer: `ddr_axi4` queues writes, and BUSY rises only when its
  queue is full, after 15 to 20 us. A lost save word leaves the old bytes in the slot; nothing reports it.
- **MSU-1 data**: `msu_data_store` drops a step that comes while its read is open. Every later byte is then wrong until the next seek.
- The longest waits measured on this port are 3.4 us and, once, 28.5 us, on the scaler's side. The core's own are not measured (OPEN).
  So bad loads are likely now and then, bad saves are rare. No board has shown either.

## The fix

`de25/rtl/ddram_a5.sv` in place of `rtl/ddram.sv`, in the DE25's file list only. It is the Super Game Boy port's file without the
region switch's `idle` output. The unused write port is gone, so `SNES.sv` no longer ties it off.

- Each read stream has 32 words of read-ahead, refilled in bursts of 8: at least 24 words (71 us) are in hand when a refill starts.
  A load's first word is answered when 24 words are there; the handler waits for it. An MSU seek is answered at its first word.
- A write is taken at the first clock after its request, into a queue of 16 words (48 us of a save), so the save never waits.
- SIM: 0 wrong bytes with stops of 28.5 and 45 us, with a plain latency of 1.8 us, and with a stop right behind a load's first words.
- MSU-1 **audio** does not use this port (it is a download). MSU-1 **data** keeps its handshake: `MSU.sv` and `msu_data_store.sv` are
  unchanged and run in the bench, seeks into a running read-ahead included.
- Where the MSU data steps over `0x2200_0000` a new stream starts, with one plain read's wait, as on the DE10. The base below avoids it.
- Size (EST): 14 MLABs (140 ALMs) and 300 more registers; the LUTs go from 395 to 343 (yosys). Together 150 to 300 ALMs more, so
  about 45,800 to 45,950 of 46,800. The fit is the judge.

## The MSU-1 data address

`docs/DE25.md`: CPU address = core address + `0x8000_0000`, and the core can reach only core `[0x1E00_0000, 0x4000_0000)`. The kernel
and its programs have no memory there: the device tree of the Buildroot image reserves all of it. The base comes from the host
(`rtl/hps_ext.v`, word 3). With the DE10's base, `0x2060_0000` (READ in the system's docs; what the host really sends here is OPEN):

| MSU-1 file bytes | Core address | CPU address | What is there on this board |
|---|---|---|---|
| 0 to 2 MiB | `0x2060_0000` to `0x207F_FFFF` | `0xA060_0000` to `0xA07F_FFFF` | the end of `/dev/fb0` (`0xA000_0000`, 8 MiB). On screen only in a 1080p framebuffer (lines 818 to 1079); not at 640x480 |
| 2 to 18 MiB | `0x2080_0000` to `0x217F_FFFF` | `0xA080_0000` to `0xA17F_FFFF` | Main's second and third 8 MiB framebuffers |
| 18 to 26 MiB | `0x2180_0000` to `0x21FF_FFFF` | `0xA180_0000` to `0xA1FF_FFFF` | the rest of the framebuffer reservation, unused |
| from 26 MiB | from `0x2280_0000` | from `0xA280_0000` | memory reserved for the core: no conflict |

So a data file can overwrite Main's pictures, and whatever Main or the console draws there overwrites the file. Neither can hit
memory the kernel allocates.

**Proposal** (SPEC H5 a; the host's change, no RTL): on this board the host sends base `0x2200_0000` and loads by the same rule as
now, 8 MiB added from `0x2200_0000` up. The data then fills core `0x2280_0000` to `0x3F7F_FFFF` (CPU `0xA280_0000` to `0xBF7F_FFFF`).
The host's size limit must become `0x1D00_0000` (464 MiB): with the DE10's `0x1F20_0000` a file would run over the savestates at
`0x3F80_0000`. (That limit and the 8 MiB step together pass `0x3F80_0000` on the DE10 too.) The core follows the base it is sent, so
the host changes its load address and the word it sends together, in one version. Nothing is changed here.

## Released states

The core of `de25-snes-20261218` has the fault. The format is unchanged, so its states load in the new core. A state that loads
wrongly in the old core is probably good: the load is the likelier fault. One saved during a long stop can hold wrong bytes, and
nothing in the file tells.

## Checks

| Check | Result |
|---|---|
| `tb/de25/snes_ddram.sh` | PASSED: 8 runs with 0 wrong bytes, the DE10's text fails, 5 planted faults caught |
| `tb/de25/snes_elab.sh` (new: slang on `de25_top` with this core; VHDL ports not checked) | PASSED, 0 errors |
| `tb/de25/snes_de10_same.sh` | PASSED, 39 checks, 0 deltas |
| `port-check.py --pre SNES_DE25`, `lint-a5.sh --strict --allow-missing`, `tb/de25/static.sh` | passed, 0 findings; PASS (35 listed); PASS |
| `tb/de25/snes_sdram.sh` | not run: nothing of the SDRAM changed |
| Quartus, board | **not run** |

## Board test

1. 1080p output, a still scene (a paused game), slot 1. Save, load, save again; copy the state file after each save and compare
   the two. From `0x8`: marks and stack, then from `0x13` WRAM (128 KiB), VRAM, OAM, CGRAM and sound RAM. The save count (first 4
   bytes) differs; frame counters, registers and running sound may. The fault shows as a wrong group of 8 bytes, aligned to 8,
   where nothing should have moved: VRAM and CGRAM above all.
2. Do it 20 times, with SD card or network traffic from Linux in 10 of them. Once each with an SA-1, a GSU and a CX4 title.
3. Load a state made by `de25-snes-20261218`.
4. A data-streaming MSU-1 title for 30 minutes, once the host's base has moved.

## Framework 206dc07 (not built, not run on a board)

- Same function on the merged framework: no new lane is on. `de25/macro_disposition` lists `MISTER_SMALL_VBUF`.
- `save_idle` (docs/DE25.md, "Telling the host that a save has changed"): `save_we` in `SNES.sv` is the save RAM's two write
  enables, registered. A savestate's load, the fill at a game load and the host's own load pass through them too.
