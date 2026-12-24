# SNES on the DE25-Nano: port design and specification

Status: design, 2026-12-08, revision 2 (review round 1; Appendix D is the review log). Nothing here has been compiled,
simulated or run on a board for SNES. No Quartus build was made for this document.

Labels: **VERIFIED** = read in the source or printed by a tool while writing this. **COMPUTED** = arithmetic on cited
figures. **INFERRED** = a reading that no compile, simulation or board run has shown. **UNVERIFIED** = a figure this
document does not hold (datasheet values above all).

Paths: `S/` = this checkout (`/mnt/source/SNES_MiSTer-de25`, branch `de25-snes`). `F/` = the framework
(`/mnt/source/wt-de25-fw`, Template_MiSTer `de25-framework`, head 8b290c9; since revision 3 the route-A framework,
`/mnt/source/wt-de25-fw-routea`, `de25-framework-routea` 89fc960: `F/` line numbers below are 8b290c9's, and
`F/docs/DE25-VIDEO-INTERFACE.md` overrides every other `F/` text on clocks). `N/` = the NES port
(`/mnt/source/wt-nes-de25-ocram`, committed head 7e60020). `P/` = the PSX port (`/mnt/source/wt-psx-casc`, head
462a228). `B/` = `/mnt/source/de25-bench`. `D10/` = the DE10 reference build of this same commit
(`/mnt/source/SNES_MiSTer-upstream-build`, read only). The software on the HPS that drives LW and OCRAM is "the host
Main". `BR/` = `/mnt/source/Buildroot_MiSTer`. A parallel N64 design (`/mnt/source/N64_MiSTer/de25/SPEC.md`) exists as
of revision 2; nothing here depends on it.

## 0. Decisions at a glance

| # | Decision |
|---|---|
| D1 | Base is c61bfd4. This file is the branch's first commit (T00). Cherry-pick upstream 3ac236a (refresh during download) as the first code commit. Merge the other four post-release commits just before the first tagged release. (Done 2026-12-24, up to 03fd652: ROUTEA-NOTES.md.) |
| D2 | SDRAM keeps the DE10 controller's schedule cycle for cycle. It already has tRCD 2, CL2 and READ+3T capture. No NES-style schedule change. One DE25-only change is held in reserve: a paired ch1 access two slots later (2.5), which no `clk_sys` edge can see. |
| D3 | A tester that wraps this controller (MemTest_MiSTer, new branch `de25-memtest-snesctl`) sweeps the clock phase on the board, until a failing phase is in hand on each side of the clean span, **before fit 1 (T15)**. Core RTL that does not depend on the phase (T07-T12) proceeds meanwhile. Start value 6747 ps. |
| D4 | Cart ROM, BS-X memory and WRAM stay in SDRAM chip 0. BSRAM, VRAM, ARAM and every small RAM stay in block RAM. Savestates and MSU-1 data stay in DDRAM. DDRAM2 is not used. |
| D5 | NTSC image: one IOPLL, `85.909091 42.954545 21.477273 85.909091@6747ps`, +0.13 ppm. No cascade. `CLK_VIDEO` at 0 ps. Route A: its reference is `CLK_50M` = BF23, never trimmed; no clock of the core comes from `pll_pix` or V16. |
| D6 | PAL: no clock mux. A second image from the same RTL with a PAL `de25/core_mhz` (-75.56 ppm). A cart whose region differs from the image runs with the console's own ratios at the image's speed (0.92 % off). |
| D7 | Link tiers, phase 1: LW pads, OCRAM OSD, OCRAM downloads (GAP 6), every SPI fallback kept. Phase 2: BSRAM saves on an OCRAM mount slot. Mouse, keyboard, status, RTC, MSU control stay on the link. Testing the fallbacks needs a host switch or one SPI-reference build (H8). |
| D8 | Two-clock RAMs: GSU cache becomes two simple dual-port copies; CX4 data RAM becomes two copies on a 2x clock (`CLK_VIDEO`) with phase enables. Mixed-width RAMs become byte lanes. All benched against Intel's models. |
| D9 | All coprocessors in one image. Estimate 86 % ALMs, 89 % M20K. A reduced-coprocessor revision is not planned; section 5.5 gives the trigger for one. |
| D10 | Dropped on this board: run-time PAL retune, SNAC, Miracle Piano/MIDI, SNI, analog and direct video. `vsync_adjust` returns with route A (3.4). |
| D11 | Fit 1 constrains the ch0 return path at one `clk_mem` (2.4): a consumer that latches at M8 has no more, on the DE10 either. No DE10-style 23 ns allowance. |
| D12 | MSU-1 data must stay clear of Linux's `fb0`, which sits on the DE10's MSU base on this board (2.6). The base is the host's word: no RTL change (H5). |

## 1. Scope and base

**Goal.** The DE10 core's behaviour, cycle for cycle at the `clk_sys` level, on the DE25 framework: every coprocessor
`S/rtl/main.v:146-156` builds (DSPn/OBC1/S-RTC, CX4, S-DD1, GSU, SA-1, SPC7110, BS-X, Sufami Turbo, MSU-1, savestates),
with LW pads and OCRAM bulk tiers and the SPI link as fallback for each.

**Base.** `de25-snes` at c61bfd4, the commit of release SNES_20260823 (`S/releases/SNES_20260823.rbf`). `D10/` holds a
Quartus 17 fit of the same commit, so every DE25 figure can be set against a DE10 figure of identical RTL.

**Upstream after the base** (`git log c61bfd4..origin/master`, VERIFIED):

| commit | what | files | take |
|---|---|---|---|
| 3ac236a | SDRAM refresh during cart download; WRAM clear and save load after it | `SNES.sv` +35/-9 | **now**, first commit on the branch |
| c2b4bae, cd7fd14 | CX4 DMA cycle, CX4 register mirrors | `CX4.vhd` | before the first release |
| bdcd33c | Audio Clock default becomes Real | `SNES.sv:202`, `DSP.vhd:239` | before the first release |
| 4c2b746 | Window color-math regression (#524), a regression of #508 = the base commit | `PPU.vhd` | before the first release |

- **Why 3ac236a now.** At c61bfd4, `rd0` is forced to 0 while a download runs (`S/SNES.sv:766`) and `rfs1` is 0 while
  RAM clears (`S/SNES.sv:777`); a refresh is only ever issued from an `rd0` edge (`S/rtl/sdram.sv:286-301`). So bank 2
  (WRAM), cleared at the *start* of the download (`S/SNES.sv:666`), gets no refresh for the whole download, and bank 0
  gets none while a ROM above 8 MB fills bank 1 (INFERRED from the row and bank split, `S/rtl/sdram.sv:334-342`, `:482`). The 1.8 V parts' retention is unmeasured. The fix also changes the
  download and save-load wiring that the DE25 edits touch, so it goes in first.
- **Why the rest later.** Bring-up compares against the DE10 release rbf. The four commits touch `CX4.vhd`, `PPU.vhd`,
  `DSP.vhd` and one OSD string, with no resource effect (INFERRED from the diffs' size), so they merge cleanly after
  bring-up and before the tag. The release then equals origin/master at 3ac236a plus the port.

**Not in scope.** New accuracy work; anything in the other `/mnt/source/SNES_MiSTer-*` checkouts; the host Main; a
framework change (section 6 lists none as required).

## 2. Memory

### 2.1 Where each memory lives

| data | DE10 | DE25 | why |
|---|---|---|---|
| cart ROM (to 16 MB), BS-X PSRAM/flash, savestate handler at `0xFF0000` | SDRAM ch0, banks 0/1 | **the same**, chip 0 | deterministic, 2-MCLK deadline (2.3) |
| WRAM 128 KB | SDRAM ch1, bank 2 | **the same** | 64 M20K in block RAM does not fit (5.2) |
| BSRAM 256 KB | block RAM | **block RAM**, two byte lanes | GSU and SA-1 need one-clock access |
| VRAM 2x32 KB, ARAM 64 KB, CGRAM, OAM, coprocessor RAMs and ROMs | block RAM, MLAB | **the same** (forms in 5.3) | cycle-exact |
| savestate slots, 4 x 1 MB at `0x3F80_0000` | DDRAM | **DDRAM** | the host reads them; inside the aperture `[0x1E00_0000, 0x4000_0000)` (`F/docs/DE25.md:332-336`) |
| MSU-1 data (DE10: `0x2060_0000` up) | DDRAM, host-loaded | **DDRAM**, at a host-chosen base clear of `fb0` (2.6, H5) | the host loads at RAM speed; DDRAM2's CPU window is 17-33 MB/s (`F/docs/DE25.md:428-430`) |
| MSU-1 audio | `ioctl` index 2 into a 1024x32 FIFO | the same stream, over the OCRAM download ring or SPI | no memory port |
| DDRAM2 (fabric LPDDR4B) | none | **not used** | 1,930 ALMs + 29 M20K + 1.19 s per load (`F/docs/DE25.md:436`), no client |

Only chip 0 is used: `SDRAM_nCS` is always 0 (`S/rtl/sdram.sv:462-471`), row = `a[13:1]`, column = `a[22:14]` (9 bits),
4 banks x 8 MB = 32 MB of the 64 MB chip (`S/rtl/sdram.sv:482-484`).

### 2.2 The controller's timing against the 1.8 V parts

Counted from `S/rtl/sdram.sv` (VERIFIED by reading). M0 = the `clk_sys` edge at which a request rises; Mn = the nth
`clk_mem` edge after it (`clk_mem` = 4 x `clk_sys`, T = 11.640 ns).

| event | ch0 read | ch1 read | ch0 / ch1 write | source |
|---|---|---|---|---|
| ACTIVE at the pin registers | M1 | M2 | M1 / M2 | `:334-342` (combinational on `rd0 && !old_rd0`), `:355`, `:376-378` |
| AUTO REFRESH, in ch1's ACTIVE slot | M2, only if ch0's word did not change and `rfs1` | | | `:299`, `:355-358`, `:463` |
| READ/WRITE with auto-precharge | M3 | M4 | M3 / M4 | `:360`, `:366`, `:380-392` |
| DQ captured | M6 (READ + 3T) | M7 | | `:414`, `:427` |
| data at the core | through the bypass from M6, from `dout_buf[0]` from M7 (`:439-440`; 2.4) | `dout_buf[1]` from M8 (`:441`) | | |

The frame is 8 clocks, not 4: `st_num` runs 1 to 8 (`:177`), two `clk_sys` periods. A ch1 write that shares its request
edge with a ch0 read is the case that uses the second half: `st_num <= 1` wins (`:270-313`), the read runs first, and
the write goes out in slots 5 and 7, ACTIVE at M6 and WRITE at M8 (a DMA from ROM to `$2180`).

| parameter | this controller at 85.909 MHz | IS42VM16320G-6 (sheet: IS42/45VM16320G Rev. 0A, May 2024, PRELIMINARY; "DS" = its page) | status |
|---|---|---|---|
| tCK at CL2 | 11.640 ns | 10 ns min (DS p.22, Table 11) | inside the rating |
| tRCD | **2 clocks, 23.28 ns, every path** | 18 ns min (DS p.22) | met; the NES fault is absent |
| capture | READ + 3T (M6) | | the cycle NES's and MemTest's controllers use (`B/memtest-sweep-20261207/RESULTS.md`) |
| tAC, tOH at CL2 | sampled 34.92 ns after READ leaves the pin registers | tAC2 8 ns max (DS p.22), counted from the edge CL - 1 after READ (Figure 6, DS p.10, and its text); tOH 2.5 ns min with the 30 pF load, 1.8 ns (tOHN) with none (DS p.22; load DS p.20, Table 9); tLZ 1.0 ns, tHZ2 8 ns (DS p.22) | the read window, below; reading confirmed |
| tRAS | READ or WRITE with auto-precharge **2 clocks (23.28 ns) after ACTIVE**, every access | 42 ns min (DS p.22). **The sheet does not say whether auto-precharge holds off until tRAS has passed**: its only tRAS rule is that a PRECHARGE command to a Row Active bank is illegal before tRAS (DS p.12, p.15 note 7), and its Read/Write with Auto Precharge states say nothing of tRAS (DS p.13) | **UNKNOWN from the sheet; 23.28 ns is 18.7 ns short of 42 ns if there is no lockout.** NES's board pass with the same ACTIVE-to-READ spacing is supporting evidence, not proof. The sim model builds lockout in (`sdr_model.sv:164`, `:170`), so it cannot flag this |
| tRRD, ch0 ACTIVE to ch1 ACTIVE | **1 clock, 11.64 ns** | **12 ns min (DS p.22; "Illegal if tRRD is not satisfied", p.16 note 11)** | **short by 0.36 ns (3 %): outside the rating at this clock.** New on this board: NES's tester never issued two ACTIVEs a clock apart. T05's phase B and the late-ch1 schedule (2.5) are now the plan for it, not a precaution |
| tRC, same bank | 8 clocks or more, 93 ns | 60 ns min (DS p.22; guaranteed by design, note 5) | met |
| tRP | not separately counted: auto-precharge after the access; the next ACTIVE to that bank is 8 clocks or more later | 18 ns min (DS p.22) | INFERRED met |
| tRFC | REFRESH at M2, next ACTIVE M9 or later, 81.48 ns | 80 ns min (DS p.22; the sim model has 72 ns) | met by 1.5 ns; the model's 72 is too lax and is set to 80 |
| tDPL, tWR, tDAL | WRITE with auto-precharge, next ACTIVE to that bank 8 clocks or more later | tDPL 15 ns, tWR 15 ns, tDAL 30 ns min (DS p.22; note 7, p.23) | met |
| tIS, tIH (command, address, DQM, data) | | tCMS = tAS = tDS 1.5 ns, tCMH = tAH = tDH 1.0 ns min (DS p.22); the sim model has hold 0.8 ns | the command-hold edge in the read-window table moves 0.2 ns down (about 10.6 ns) |
| tCH, tCL | 50 % duty | 2.5 ns min each (DS p.22) | met |
| refresh | opportunistic: only in the S-CPU's refresh window, and only when the ROM word repeats | 8192 rows per 64 ms (tREF, DS p.22 and note 11 p.23: 16 ms above 85 C for the A2 grade only) | to measure (`dbg_numrfs_in_64ms`, `:503-522`) |
| mode and extended mode defaults | init sequence at `S/rtl/sdram.sv:71` | the mode register powers up unknown and must be loaded (DS p.8); extended mode register (driver strength, PASR) powers up unspecified, is loaded after two AUTO REFRESH (DS p.8, Figure 5 p.7: E7-E5 = 000 full strength, E2-E0 = 000 all banks) | the controller's init writes the mode register; whether it loads the extended one is T04's to check |
| CL3 (reference) | | tCK3 6 ns min, tAC3 5.5 ns max, tHZ3 5.5 ns (DS p.22) | the CL3 remedy in 2.5 |

`RASCAS_DELAY = 1` (`S/rtl/sdram.sv:60`) is not the run-time tRCD: it paces only the init sequence (`:71`, `:329-331`).
Run-time commands come from `st_num`.

**The read window (COMPUTED; tAC and tOH are the sheet's, the board delays x are UNVERIFIED).** An SDR part drives read data from the clock edge CL - 1
after the READ edge: valid tAC after that edge, held tOH after the next. The bench model is written that way
(`B/nesctl-tester/sdr_model.sv:128-138`, `B/nesctl-tester/SIM.md:12`), and the sheet's pairing of tAC 8 ns with a 10 ns
minimum cycle at CL2 fits no other reading; T03 confirmed it from the sheet's Figure 6 (DS p.10). Let p be the `SDRAM_CLK`
phase and x the loop delay the phase does not include (clock output cell, board out and back, input cell; unmeasured).
READ leaves the pin registers at M3, the chip registers it at M3 + p, and `rbuf` samples at M6 = M3 + 3T:

| edge | condition | x = 4.0 ns (`SIM.md:70-74`'s guess) | x = 1.5 ns | set by |
|---|---|---|---|---|
| read hold (lower) | p >= T - tOH - x | 5.1 ns (158 degrees) | 7.6 ns (236 degrees) | silicon: tOH, shortest cold and at high VDD |
| read setup (upper) | p <= 2T - tAC - x | 11.3 ns (349 degrees) | 13.8 ns (past 360) | silicon: tAC, longest hot and at low VDD |
| command setup (lower) | p >= tIS + output skew | about 2.5 ns (77 degrees) | the same | FPGA output cells and board; drifts little |
| command hold (upper) | p <= T - tIH - output skew | about 10.6 ns (328 degrees; tIH 1.0 ns, T03) | the same | FPGA output cells and board; drifts little |

- **The phases measured clean so far, 135 to 225 degrees (4.36-7.28 ns), sit at or below the datasheet hold edge**
  unless x is 4.8 ns or more. Below that edge the capture rests on the part still driving after tOH (until tHZ) and
  then on the floating bus keeping its value: typical behaviour, not a datasheet figure. The DE10's inverted clock
  (5.82 ns) is in the same position, so this is the DE10's margin carried over, not a new exposure.
- **Which measured edge is which is not known.** The 90-degree failure may be read hold or command setup. No phase
  above 225 degrees has been run, so the upper edge has never been seen.
- **A phase between about 7.7 and 10.6 ns (238 to 328 degrees) meets all four conditions for every x from 1.5 to
  4.5 ns.** That is where 2.5 looks next, and why its sweep goes up, not only around 208 degrees.

**Does the cycle-exact timing survive? The command schedule does, unchanged. The read capture does at a phase the
board has to supply.** The DE10 schedule already meets what broke NES (tRCD), and the clock is inside the CL2 rating
(unlike PSX's). The controller therefore ships with the DE10's command schedule, bit for bit at the pins (acceptance of
task T04). The evidence on this board is narrower than "proven" (`B/memtest-sweep-20261207/RESULTS.md`,
`B/nesctl-sweep-20261207/RESULTS.md`):

- MemTest's own controller (tRCD 3) ran clean at 135, 180, 208 and 225 degrees, 3 minutes each; 90 degrees failed.
- NES's controller with tRCD 2 ran clean at **208 degrees only** (0 bad bytes in 10 minutes, 50 loops, tester 310bba1).
  At 180 and 225 degrees it showed 12 bad bytes with the earlier tester 413d454, attributed to a tester artifact and
  not run again.

What is new on this board, and what the tester must show:

1. **tRRD at 1 clock** between banks, on parts whose figure this project does not hold.
2. **Refresh adequacy** under SA-1 and GSU traffic, where repeated-word reads are rare.
3. **The board phase** for this controller's pin registers, with a failing phase found on each side of it (2.5).
4. **Auto-precharge 2 clocks after ACTIVE** against the part's tRAS rule (T03 for the rule, T04's model for the count).

The FPGA-side closure of the request and return paths is a separate matter (2.4).

### 2.3 Edits to `rtl/sdram.sv` (all under `` `ifdef MISTER_DE25 ``, DE10 text kept under `` `ifndef ``)

| # | site | edit |
|---|---|---|
| 1 | `:527-547` `altddio_out` | `de25_sdram_clk` on a new input `clk_ph` (the PLL's fourth output), as `N/rtl/sdram.sv:322-323` |
| 2 | `:474-478` `SDRAM_DQ <= 'Z` in a clocked block | `inout` wire, `dq_out` and `dq_oe` registers loaded every clock, as `N/rtl/sdram.sv:112-116` |
| 3 | `:427` `if (data_read) rbuf <= SDRAM_DQ` | `rbuf <= SDRAM_DQ` every clock (the pin's input register). The M6 bypass and the `dout_buf` loads at `:434-436` then read the same sample they read on the DE10: no added stage (INFERRED; T04 proves it) |
| 4 | `:85-86` `reset = 5'h1f`, `init_old = 0` inside the block | module scope; Quartus Pro re-applies an in-block initial value every clock (`F/docs/DE25.md:135-140`), so the init counter would never count |
| 5 | `S/SNES.sv:759` `.init(0)` | `.init(sdram_init)`: `!clock_locked` through two `clk_mem` flops, `sdram_init_sr`, as `N/NES.sv:993-997`, with the false path to flop 0 |
| 6 | `:459`, `:480-490`, `:493` `SDRAM_A`/`BA` hold when idle; DQM = `SDRAM_A[12:11]` | keep the logic. Acceptance: the fit report shows a register in the I/O cell for every `SDRAM_*` pin (`F/de25/de25_pins.tcl`: `FAST_OUTPUT_REGISTER ON -to SDRAM_*`). If any is not packed, write explicit pin registers beside fabric copies that carry the hold (INFERRED need) |
| 7 | `:505` DEBUG `cnt` | module scope; DEBUG ports become a build option of the tester and of a diagnostic core build |
| 8 | `:350-378` ch1's slots: **in reserve**, built only if 2.5's phase B fails or 2.4's S-A2 is chosen | under `SNES_DE25_CH1_LATE`: a ch1 access paired with a ch0 access takes ACTIVE in the M4 slot and READ/WRITE at M6; capture M9, `dout_buf[1]` at M10 (2.5). The only edit that changes the pin schedule |

SNI stays compiled (its requests never arrive: the DE25 has no UART) so the DE10 logic is not forked.

### 2.4 The request and return paths: the one place the port may have to choose

- **DE10 request path: one `clk_mem`.** `clk_sys` registers at M0, through the mapper's address logic, the
  `MAP_ACTIVE` mux (`S/rtl/main.v:1043-1210`), the 23-bit compare `raw_req_test` (`S/rtl/sdram.sv:136`) and the command
  decode, into the pin registers at M1.
- **DE10 return path: also one `clk_mem` for a consumer that latches at M8, not two.** DQ is sampled into `rbuf` at M6
  (`:427`). `dout0` is a mux, `data_read0_new ? rbuf : dout_buf[0]` (`:439-440`). At M7 `data_read0_new` falls and
  `dout_buf[0]` loads (`:429-436`); in a paired cycle `rbuf` also takes ch1's word at M7. So what a `clk_sys` register
  samples at M8 is set by registers launched at M7: 11.64 ns. No `clk_sys` edge of either polarity falls between M6
  and M7, so for a request that rises on a `clk_sys` rising edge the bypass alone feeds no sampler (INFERRED; T14a looks
  for requests launched on the falling edge). `dout1` is `dout_buf[1]` (`:441`), loaded at M8: an M8 sampler sees the
  old word, and the first edge that can use the new one is M12, four clocks later.
- **M8 consumers exist** (VERIFIED by reading). SA-1: `CLK_CE` toggles every `clk_sys`
  (`S/rtl/chip/SA1/SA1.vhd:280`), `ROM_RD_N <= CLK_CE` (`:537`), so the request rises at the edge where `CLK_CE` falls,
  and `EN <= ENABLE and CLK_CE` (`:300`) latches the CPU's data two `clk_sys` later, at M8. The other mappers are not
  traced: T14a.
- **DE10 constraints hide both paths.** `S/SNES.sdc:15-35` allows 20 ns on the request path and `:37-40` 23 ns on the
  return, twice what an M8 consumer has. `D10/` reports `clk_mem` at -0.167 ns and `clk_sys` at +0.256 ns; INFERRED:
  those are these two windows. Which consumer sits behind the 22.7 ns path is not known. The DE10 works, so either its
  M8 consumers' real paths are under 11.64 ns, or the change at M7 does not disturb them: in a ch0-only cycle the DE10's
  `rbuf` holds (it loads only on `data_read`) and both mux inputs carry the same word, so only a select glitch is
  exposed (INFERRED). Edit #3 of 2.3 removes that second protection (`rbuf` changes every clock), so this port may not
  copy the DE10's 23 ns.
- **Which launch registers move on the request edge** (VERIFIED by reading; the rest are stable a `clk_sys` earlier):
  SA-1 (`ROM_RD_N <= CLK_CE`, `S/rtl/chip/SA1/SA1.vhd:537`, address combinational from `P65_A`, `:381-389`, `:498-536`);
  DLH (`ROM_ADDR` and `ROM_RD` registered on the same `SYSCLKR_CE` edge, `S/rtl/chip/DSP/DSP_LHRomMap.vhd:369-381`: a
  shallow register-to-pin path); GSU, CX4, S-DD1 and SPC7110 by the same reading (INFERRED, not traced).
- **The controller is self-timed in whole `clk_mem` steps** (VERIFIED by reading `:200-301`, `:334-338`): it detects the
  request edge in its own domain, so a request acted on one `clk_mem` later runs the same schedule one `clk_mem`
  later. ROM data is then in `rbuf` at M7, an M8 sampler reads it through the bypass, and `dout_buf[0]` follows at M8.
  The core sees the same values at the same `clk_sys` edges (INFERRED; T04's bench compares `dout0`/`dout1` at `clk_sys`
  edges). The M8 sampler's path is again one `clk_mem`, now from the I/O-cell register instead of a fabric one.

So the splits below give the same core behaviour, and timing closure picks one:

| split | request | ch0 return to an M8 sampler | change | when |
|---|---|---|---|---|
| **S-A (fit 1)** | 1 T = 11.64 ns, through the compare and decode into the pin registers | 1 T, from `dout_buf[0]` and `data_read0_new` (fabric registers, launched at M7) | none: DE10 text | fit 1. No exception on the request path; no multicycle on anything `dout0` depends on (5.4) |
| S-B | strobes: 1 T into one fabric register each. Addresses and write data: 2 T to the pin registers | 1 T, from `rbuf` in the I/O cell and the select (launched at M7) | `MISTER_DE25`: one `clk_mem` register on `rd0/wr0/rd1/wr1/rfs1` only; the controller reads the addresses a clock later, as `N/rtl/sdram.sv:119-123` does (their `clk_sys` registers hold them for 4 clocks) | S-A's request path fails. Second choice: its return is the same class as S-A's, not a clock worse as revision 1 said |
| S-A2 | as S-A | 2 T: `dout0`'s source loads at M6 and nothing it depends on changes before M9 | `MISTER_DE25`: `rbuf` keeps the DE10's enable (`if (data_read)`) in the I/O cell; a paired ch1 capture moves to M9 (edit #8 of 2.3); the select holds from M6 until `rbuf` next loads | the return fails at 1 T. Needs an I/O-cell input register with a clock enable (UNVERIFIED on Agilex 5: NES's capture has none, `N/rtl/sdram.sv:278`; the fit report decides) and T14a's request spacing. T04 arm (g) |
| S-A' | 11.64 + d ns | 11.64 - d ns | PLL outputs 0 and 3 moved by d ps; see below | S-A's request misses by less than d **and** its return has more than d to spare; d up to about 2000 |
| S-C (last resort) | 2 slots of 9.31 ns | 2 slots | controller at 5 x MCLK, CL3: `107.386364 42.954545 21.477273 107.386364@P`, +0.13 ppm, M 189 N 4 C 22/55/110/22 (VERIFIED with `pll-search.py`). A controller rewrite; tRCD 2 clocks = 18.6 ns | only if all above fail |

**S-A' in full.** PLL output 0 is not only the SDRAM controller's clock. It is `DDRAM_CLK` (`S/SNES.sv:1372`), and
`ddram.sv` samples `clk_sys` toggles together with their addresses and data on one edge (`rom_req != rom_ack` with
`rdaddr`/`rom_din`, `rd_req2 != rd_ack2` with `rdaddr2`; `S/rtl/ddram.sv:84-135`). It also clocks the download
registers (`S/SNES.sv:733-738`; after 3ac236a they sample `dl_wr`, `ioctl_wr`, `addr_download` and `ioctl_dout`). With
`clk_mem` at +d, every `clk_sys`-to-`clk_mem` transfer gets a d ns setup relation to the edge d after its launch, and a
toggle can be taken at that edge while its address is taken a clock later. So S-A' is three things, not one:

1. Under `MISTER_DE25`, `DDRAM_CLK = clk_sys`. `ddr_axi4` crosses the core's clock itself and takes any clock up to
   160 MHz (`F/sys/de25/sys_top_de25.sv:2629`, `F/docs/DE25.md:343-347`); 21.48 MHz x 64 bit is 172 MB/s (COMPUTED),
   above what MSU data and savestates use. Cost: `ddram`'s request-to-data latency grows in `clk_mem` terms, which
   widens the MSU prefetch exposure of 2.6; T18 measures it again.
2. `set_multicycle_path -end -setup 2` and `-hold 1` from `clk_sys` to every remaining `clk_mem` endpoint (`sdram`,
   `sdram_download_*`), so each is taken at T + d and the fitter must hold every such path longer than d.
3. The count of endpoints that received hold padding, and the ALM use after it, are acceptance figures of T15b. Several
   hundred endpoints are expected (two 23-bit addresses, 16-bit data twice, strobes, the download block); revision 1's
   "about 150, the fitter's to pad" is withdrawn.

T14a lists the crossings before S-A' may be chosen.

**The launch rule.** Before relaxing anything on the request path, task T14b lists per mapper which launch registers
are stable before the strobe; only those may get a multicycle exception. An exception by blanket pattern, as
`S/SNES.sdc:15` has, is not allowed here: NES's equivalent paths were 11.5-12.9 ns on this device (`N/` commit 70de53a;
`BR/docs/de25-memory-interfaces.md:89-90`), and a path between one and two clocks makes the pin registers, `st_num` and
`addr[0]` disagree about the request.

CPU Turbo and SuperFX Turbo are clock enables (`S/rtl/CPU.vhd:244-262`, `S/rtl/chip/GSU/GSU.vhd:472`). They stay under
every split. If T14a shows that a Turbo option creates an M8 consumer the normal speed does not have, and only that
path fails, the option is hidden before the split is changed.

### 2.5 The bench sweep that precedes fit 1

MemTest's own controller was clean at this clock from 135 to 225 degrees over 3 minutes; NES's with tRCD 2 was clean
at 208 degrees (2.2). Neither shows this controller's pin registers, two ACTIVEs a clock apart, this refresh pattern,
or either edge of the window. So:

- **Tester.** MemTest_MiSTer branch `de25-memtest-snesctl` from `de25-memtest-nesctl` (310bba1), worktree
  `/mnt/source/wt-memtest-snesctl`. `rtl/sdram_snes.sv` is task T04's `rtl/sdram.sv` verbatim. `rtl/tester_snes.sv`
  launches requests from `clk_sys` registers, as the core does. `de25/core_mhz` is the core's four-output line.
- **Traffic.**
  - A: download-shaped fill of chip 0's 32 MB with 3ac236a's write-then-refresh cadence at GAP 4 and GAP 6, then verify.
  - B: paired slots, a ch0 read on bank 0 or 1 and a ch1 read or write on bank 2 from the same request edge, random
    rows (the tRRD stress), with read-back. The read-plus-write pair exercises the M6/M8 slots.
  - C: SA-1-shaped ch0 reads every 2 `clk_sys` on new words, with ch1 traffic at 8-MCLK spacing.
  - D: refresh starvation: only S-CPU-window refreshes (40 of every 1364 MCLK), then none for 1, 4 and 16 s, then
    verify rows the traffic never touched. Reports refreshes per 64 ms.
- **Display.** As the NES tester: failed-phase flags, loops, bad bytes; plus the refresh count.
- **Phases, one build each** (T = 11640 ps; the IOPLL steps 66.14 ps, an eighth of the 1890 MHz VCO period, and rounds
  what `core_mhz` asks for: 6747 ps is taken as 102 steps):

  | phase | ps | steps | why |
  |---|---|---|---|
  | 135 degrees | 4365 | 66 | MemTest's lowest clean point; never run with tRCD 2 |
  | 180 degrees | 5820 | 88 | the DE10's `altddio` equivalent; NES's run here was not clean of the tester artifact |
  | 208 degrees | 6747 | 102 | NES's value: the start value for the core |
  | 225 degrees | 7275 | 110 | as 180 degrees: to be measured with this controller, not assumed |
  | 247.5 degrees | 8003 | 121 | first point inside 2.2's all-conditions span |
  | 270 degrees | 8730 | 132 | upper side |
  | 292.5 degrees | 9458 | 143 | upper side |
  | then outward, only as needed | 10185 (315), 10913 (337.5); 3638 (112.5), 2910 (90) | 154, 165; 55, 44 | until one failing phase is in hand on each side |

  Seven builds are certain; up to four more follow from the results.
- **Pass rule.**
  1. A phase is clean when traffic A to C shows no bad byte in 10 minutes. Every build: timing met, HPS IO hash
     `DF9589F2...`, all `SDRAM_*` pins on I/O-cell registers.
  2. L = the highest failing phase below the clean span, U = the lowest failing phase above it. Both must be measured
     with this controller. If 337.5 degrees is clean, U is taken as 360 degrees (11640 ps), where the command wraps.
  3. The core's phase is the step nearest the middle of [L + 1.5 ns, U - 1.5 ns] (1.5 ns is 23 steps). The centre of
     the clean points alone is not the rule: it presumes an edge that was not measured.
  4. **Warm soak.** With the board warm (enclosed, or after an hour under load): 60 minutes at the chosen phase, and
     10 minutes at the clean phase next to L and at the one next to U. An edge that moves when warm is a silicon edge
     (2.2); the chosen phase then moves until it is 1.5 ns from where that edge was seen warm. The bench cannot cool
     the board, so the read-hold edge's worst case (cold) is covered only by the 1.5 ns.
  5. If U - L is under 3.5 ns, no phase is 1.5 ns from both. Take the middle, and record the cause before fit 1:
     pin-register packing first (2.3 #6). The datasheet window is T + tOH - tAC = 6.1 ns wide (COMPUTED), so a span
     that narrow means something other than the part's figures. CL3 (READ + 4T capture, data at M7) widens only the
     read-setup side, by the 2.5 ns between the two tAC figures, and costs what S-B costs on the return path (2.4); it
     is the remedy only if the warm soak shows U to be the read-setup edge.
- **If B alone fails at every phase** (A and C clean): tRRD. The remedy stays inside S-A, because the frame is 8
  clocks and the DE10 already puts ch1 commands at M6 and M8 (2.2). Under `SNES_DE25_CH1_LATE` (2.3 #8) a paired ch1
  access takes ACTIVE in the M4 slot and READ or WRITE at M6; a read is captured at M9 and `dout_buf[1]` loads at M10,
  still before M12, the first edge at which a `clk_sys` register can use it. tRRD becomes 3 clocks (34.9 ns). T04 arm
  (f) shows `dout0` at every `clk_sys` edge, and `dout1`/`WRAM_Q` at M12 and later, unchanged. Two conditions, both for
  T14a (INFERRED until then): no ch0 request rises on the `clk_sys` edge after a paired one (its ACTIVE at M5 would
  again be one clock from ch1's at M4), and no ch1 request follows a paired one within 2 `clk_sys`. REFRESH stays in
  the M2 slot: no ACTIVE precedes it in its frame. **S-C is kept only for the case where this schedule also fails
  phase B.** Decide with the datasheet figure (task T03) in hand, not before.
- **If D shows fewer than 8192 refreshes per 64 ms in play-shaped traffic,** it is recorded, not fixed: the DE10 runs
  the same pattern. A fix is considered only if phase D loses data inside 1 s (risk R4).

### 2.6 DDRAM and block RAM notes

- **`ddram`** (`S/rtl/ddram.sv`) runs on `DDRAM_CLK = clk_mem` (`S/SNES.sv:1372`), under `ddr_axi4`'s 160 MHz limit. Its
  write channel 1 (`wraddr`, `din`, `we_req`) is unconnected at `S/SNES.sv:1393-1421`: tie it to 0 under `MISTER_DE25`.
- **The shared port.** The core's `DDRAM_*` shares the one F2SDRAM port with the scaler, which is served first.
  Savestates poll `ddr_busy` before a load's first byte only (corrected 2026-12-24: ROUTEA-NOTES.md, "Savestates and
  MSU-1 data"; `de25/rtl/ddram_a5.sv` is the remedy for them and for MSU data). `msu_data_store`
  does not stall a read that arrives while its one-qword prefetch is in flight (`S/rtl/chip/MSU1/msu_data_store.sv:56`), and a DMA from `$2001` drains 8 bytes in
  about 3 us (INFERRED). The scaler's own waits reached 3.4 us (Buildroot_MiSTer `docs/de25-memory-interfaces.md`,
  section 2); the core's wait is unmeasured. Task T18 measures it. The remedy, if needed, is a deeper prefetch (a burst
  of N qwords into a small FIFO) under `MISTER_DE25`, not DDRAM2.
- **The host framebuffer: the overlap is on the board today.** Stock Main and the core both skip 8 MB at core
  `0x2200_0000`, the DE10's framebuffer (`S/rtl/chip/MSU1/msu_data_store.sv:39-41`). On the DE25 Linux's `fb0`
  (`MiSTer_fb`) is at CPU `0xA000_1000` + `0x7F_F000` (`B/bench-log.md:86`), core `[0x2000_1000, 0x2080_0000)`, inside
  a 32 MB reservation at CPU `0xA000_0000` (`BR/board/mister/de25nano/socfpga_agilex5_de25nano.dts:188-208`). The
  scan-out block's reset `BASE` is the same address (`F/docs/DE25.md:357`). An MSU data image at the DE10's base, core
  `0x2060_0000`, has its first 2 MB on a live framebuffer whenever this core runs, overlay or not. The base is not a
  core constant: the host sends it (`S/rtl/hps_ext.v:166`, `S/SNES.sv:1378`). The cure is therefore the host's and
  needs no RTL: dependency H5 (4.4), tested in 7.2 step 9.
- **Block RAM forms** are in 5.3; the budget in 5.2.

## 3. Clocks

### 3.1 The DE10's clocks (VERIFIED, `S/rtl/pll/pll_0002.v:36-43`, `S/SNES.sv:71-131`)

One fractional PLL: `clk_mem` 85.909080 MHz, `CLK_VIDEO` 42.954540 MHz at -4365 ps, `clk_sys` 21.477270 MHz. `SDRAM_CLK`
is `clk_mem` inverted in an `altddio_out`. PAL rewrites K through `pll_cfg` and moves all three to 85.125480 / 42.562740
/ 21.281370 MHz. There is no other retune: both Turbo options and the Audio Clock option (`S/rtl/CEGen.vhd`, a
fractional clock enable) are not PLL changes.

### 3.2 NTSC image (the default image)

```
de25/core_mhz:  85.909091 42.954545 21.477273 85.909091@6747ps
```

`pll-search.py 85.90908 42.95454 21.47727 85.90908@...` (VERIFIED run): M 189, N 5, C 22 / 44 / 88 / 22, VCO 1890 MHz.

| output | clock | DE10 MHz | DE25 MHz | error |
|---|---|---|---|---|
| 0 | `clk_mem`, `DDRAM_CLK` | 85.909080 | 85.909091 | +0.13 ppm |
| 1 | `CLK_VIDEO`, and the 2x clock of 5.3 | 42.954540 | 42.954545 | +0.13 ppm |
| 2 | `clk_sys` | 21.477270 | 21.477273 | +0.13 ppm (0 against 945/44 MHz) |
| 3 | `SDRAM_CLK` | `clk_mem` inverted | 85.909091 at the swept phase | |

- Four outputs: the limit of the core site `IOPLL_X63_Y0_N91` (`F/docs/DE25_PLL.md:56-59`). Nothing is spare.
- The next best single-PLL set is -135.54 ppm; the cascade gives nothing better. **No cascade.**
- **Route A** (revision 3, `F/docs/DE25-VIDEO-INTERFACE.md` 1 and 9): the core's `pll` takes `CLK_50M`, which is now
  BF23 (CLOCK2_50), never trimmed; V16 feeds `pll_pix` alone and is the only pin the Si5332 trims. The counters, the
  site and 6747 ps are unchanged (`pll-search.py` at 89fc960: M 189, N 5, C 22/44/88/22; `--up` finds nothing closer
  for NTSC). The qsf moves `pll_pix` to `IOPLL_X106_Y53_N346` and puts `pll_ddr` at `IOPLL_X121_Y6_N846` (bank 6F), not
  the Template's `IOPLL_X121_Y31_N846` beside the SDRAM pads, which moved the NES build's pad figures by 0.2 ns.
- Ratios are exact 4:2:1 and every C is even, so `clk_sys` has a 50 % duty for the falling-edge logic (GSU, SPC7110_DEC,
  CEGen).
- **`CLK_VIDEO` at 0 ps, not -4365 ps.** No rationale for the DE10 phase is recorded. `CLK_VIDEO` only samples
  `clk_sys`-launched video signals (`S/SNES.sv:909-930`); at either phase each launched value is captured by exactly one
  following `CLK_VIDEO` edge, so the pixel stream into the scaler is the same (INFERRED). 0 ps is also what makes output
  1 usable as the 2x RAM clock of 5.3.
- 6747 ps is the start value (the IP takes it as 102 steps of 66.14 ps, 6746 ps); task T06 replaces it.
- DSP rate, MSU-1's 44.1 kHz and every `clk_sys` constant (`S/rtl/DSP_PKG.vhd:8-11`, `S/SNES.sv:1321`) follow at +0.13
  ppm.

### 3.3 PAL

The DE25 has no run-time retune (`F/docs/DE25_PLL.md:24-25`). PAL moves all four clocks, so the framework's one-clock
selector (`de25/vid_alt_mhz`) does not cover it. **Decision: a second image, no selector.**

```
de25/core_mhz (PAL image):  85.119048 42.559524 21.279762 85.119048@6818ps
```

`pll-search.py` (VERIFIED run): M 143, N 3, C 28 / 56 / 112 / 28, VCO 2383.33 MHz, **-75.56 ppm** against 85.125480 /
42.562740 / 21.281370. The phase is written as a whole number of steps: this VCO steps 52.45 ps, and **6818 ps is 130
steps** (COMPUTED; revision 1's 6810 ps is 129.8). It is a start value only. Board delays are absolute, so nothing
scales with the period: at the PAL period (11748 ps, 108 ps longer) the read-hold and command-hold edges of 2.2 move
up by 108 ps, the read-setup edge by 216 ps, and command setup not at all. The value that keeps the NTSC choice's
distance from the read-hold edge is the T06 phase + 108 ps, rounded to a step (6747 + 108 ps gives 131 steps, 6871 ps).
T19's tester builds set the value.

| option | PAL error | verdict |
|---|---|---|
| second image, one PLL from 50 MHz | -75.56 ppm (0.27 s an hour) | **chosen**: same RTL, same proven PLL site and shape, no new framework piece |
| second image, cascaded from `pll_pix`: `de25/core_casc: 199 154 1 27 54 108 27@6798ps` | +1.74 ppm | **refused on route A** (`make-ip.sh` and `sys_top_de25` stop the build): a core clock may not follow V16's trims |
| second image, cascaded from `pll_up` on BF23: `de25/core_up: 56 1 169 149 1 29 58 116 29@6818ps` (`pll-search.py --up`, 89fc960) | +0.054 ppm | route A's form of the cascade, open to T19 if the owner wants it: a fifth PLL (`pll_up` at an IO96B site, so `pll_audio` moves to an HVIO site, as PSX's fit; it collides with this core's `pll_ddr` site), the cascade's jitter into `SDRAM_CLK`, and the phase step (VCO 2468.64 MHz) re-derived; T19's tester builds would use the same file |
| second PLL and four `de25_clkmux` | -75.56 ppm | rejected: `make-ip.sh` writes one selector only with `vid_alt_mhz`; no HVIO PLL has been shown with four fabric outputs; clock-control cells near those sites are scarce (`F/docs/DE25_PLL.md:86-88`); `SDRAM_CLK` through a selector has a different pin delay per standard |
| PAL on the NTSC clock only | +0.92 % speed | what a region mismatch does (below); not enough alone for a DE10-exact PAL |
| IOPLL reconfiguration with reset | -75.56 ppm, one image | not built by the framework (`gui_en_reconf=false`); the right long-term form, since SNES changes region under reset |

- **Both images build from one tree.** The PAL image is a one-commit branch `de25-snes-pal` (worktree
  `/mnt/source/SNES_MiSTer-de25-pal`) that changes `de25/core_mhz` and the project name (`SNES_PAL_DE25`). No RTL
  differs. The two builds can share the two build slots.
- **Region mismatch** (a PAL cart in the NTSC image, or the reverse, or the OSD's Video Region override): the `PAL`
  register still selects line counts, `MCLK_PAL_FREQ` in CEGen and MSU's `clk_rate` (`S/SNES.sv:1321`), exactly as on
  the DE10. The machine is then cycle-identical to the DE10's, with every rate 0.9205 % fast (or slow): 50.47 Hz and
  +15.9 cents for a PAL cart in the NTSC image (COMPUTED). No RTL forces the constants. The README says so.
- **Picking the image** is the user's at first (two menu entries). The host Main reloading the other image from the
  header's region is optional (H6).
- **HDMI** (route A): the host sets `pll_pix` per video mode, so `vsync_adjust=1` runs the output at the core's own
  rate as on the DE10, and `vsync_adjust=2` trims V16 (the Si5332) to follow the core's vsync, falling back to 1 when
  the chip is absent or faulted (`F/docs/DE25-VIDEO-INTERFACE.md` 5, 6). The trim moves `pll_pix` only: the console's
  clocks do not change with it. Revision 2's fixed 60.000 Hz output (a dropped frame every 10 s) is gone.

### 3.4 Dropped or changed on this board

| feature | DE10 | DE25 |
|---|---|---|
| PAL clock | `pll_cfg` retune | fixed per image (3.3); `pll_cfg` block stays under `` `ifndef MISTER_DE25 `` |
| SNAC (`O8`), Miracle Piano (`oB`), `UART31250,MIDI`, SNI (`uart_mode` 6) | user port, UART | hidden and forced off: the shell ties `USER_IN` and the UART idle (`F/sys/de25/sys_top_de25.sv:3107-3116`); with SNAC on, pad 1 would read `7'h7F` (`S/SNES.sv:1138-1165`) |
| `vsync_adjust` 0/1/2 | available | available on route A: `pll_pix` per mode, `vsync_adjust=2` by the Si5332's V16 trim (`MISTER_DE25_SI5332`); the core's clocks are on BF23 and never move |
| direct video, analog out | available | no such output on this board |
| `MISTER_SMALL_VBUF` (`S/SNES.qsf:57`) | set | no such macro in the framework; not carried |
| CPU Turbo, SuperFX Turbo, Audio Clock, cheats, savestates, MSU-1, light guns, mouse, multitap | | kept |

## 4. Interconnect

### 4.1 What the core's `hps_io` carries today (VERIFIED, `S/SNES.sv:263-316`)

`hps_io #(.CONF_STR, .WIDE(1))`: one block slot (512-byte blocks, one block a request), 16-bit `ioctl`, **no
`ioctl_wait`**, `EXT_BUS` to `hps_ext` for MSU control (UIO `0x34`/`0x35`). `HPS_BUS` goes to `hps_io` alone, so the
384-bit bus under `MISTER_LW` changes nothing else until a mux is added (4.3).

### 4.2 Phase 1: `SNES_DE25.qsf`

```
MISTER_DE25=1  MISTER_LW=1  MISTER_LW_PAD=1  MISTER_DE25_VIDEO=1
MISTER_OCRAM=1  MISTER_OCRAM_OSD=1  MISTER_OCRAM_FIO=1  MISTER_OCRAM_FIO_GAP=6
```

| function | carrier | macro | evidence on this board | fallback |
|---|---|---|---|---|
| pads 1-5 (`joystick_0..4`, multitap on port 2) | LW PAD, opcodes `0x02`, `0x03`, `0x10`-`0x12` (`F/docs/LW_BRIDGE.md:494-500`) | `MISTER_LW_PAD` | served; NES and PSX play with it (`F/docs/DE25.md:316-328`) | SPI pads (no `MISTER_DISABLE_SPI_PAD`) |
| Super Scope / Justifier aim by stick (`joystick_l_analog_0/1`, `S/SNES.sv:272-273`, `:1077-1105`) | LW PAD `0x1A` index 0, 1 | `MISTER_LW_PAD` | as pads | SPI |
| SNES mouse, mouse-aimed gun, keyboard hotkeys (`ps2_mouse`, `ps2_key`) | **SPI link** | none: `MISTER_LW_KBM` is PROVISIONAL, simulation only (`F/docs/LW_BRIDGE.md:110`) | stock path | |
| OSD | OCRAM OSD ring | `MISTER_OCRAM_OSD` | INFERRED from the PSX release that has no SPI OSD arm | SPI rows |
| ROM, BS-X, SPC, cheats, `boot1.rom`, MSU audio sectors (`ioctl` index 0/1, 4, `0xFF`, `0x40`, 2) | OCRAM download ring 1 | `MISTER_OCRAM_FIO` | PROVISIONAL: built into NES and PSX; no board run shows the ring carrying a download. It stays PROVISIONAL here until T18's byte-exact check passes | SPI download arm |
| MSU-1 data (`ioctl` index 3) | no payload on any carrier: the host writes DDR | | stock path | |
| status, `status_set`, info, mount notice, RTC, gamma, rumble, MSU `0x34`/`0x35` | SPI link | | stock path | |

Not set, on purpose: `MISTER_LW_EVT` (unserved on this board, 85-120 ALMs; PSX dropped it), `MISTER_LW_OSD` (the host
refuses it), `MISTER_LW_SECTOR_SLOT`/`_SAVE*`/`_LANE` (unserved; an LW save slot would also want the BSRAM image in
DDR), `MISTER_OCRAM_EVT`/`_UIO`/`_LANE` (bench only), every `MISTER_DISABLE_SPI_*` (fit levers, 5.5),
`MISTER_DUAL_SDRAM` (stops the build).

**`CONF_STR` field 1** under `MISTER_DE25`: `"SNES;", `` `SYS_LW_CAPS `` `"SS3F800000:100000;"` (the pattern of
`N/NES.sv:73`), without `UART31250,MIDI`. The `O8` and `oB` lines are left out and `status[8]`, `status[43]` are masked
to 0 in their uses. The DE10 string is byte-identical under `` `ifndef ``.

**The download ring and a core with no `ioctl_wait`.** The player strobes one 16-bit word every GAP `clk_sys` cycles
and the core must keep up. Counted with 3ac236a (INFERRED from `S/SNES.sv` after the pick and `S/rtl/sdram.sv`): write
strobe at T; ACTIVE at 2 `clk_mem`, WRITE at 4; the refresh request 2 `clk_sys` after the write, REFRESH at 10; the next
word's ACTIVE at 4 x GAP + 2. At GAP 4 that is 8 clocks after REFRESH (93 ns); at **GAP 6, 16 clocks (186 ns)**. GAP 6
is chosen for margin over an unverified tRFC. (2026-12-24: it is also needed. At GAP 4, 3ac236a loses the word after a write it held over an idle refresh; 5 and 6 are clean, `tb/de25/snes_refresh.sh`.) It costs almost no rate: at GAP 6 a ring word's two strobes take 559 ns,
about the 580 ns its clock crossing takes anyway, so a download runs at about 6-7 MB/s either way (INFERRED from
`F/docs/OCRAM_MAILBOX.md:583-600`). No `ioctl_wait` is added. T12's bench shows it. MSU audio cannot overrun: a sector
is only asked for with 256 words of room (`S/rtl/chip/MSU1/msu_audio.v:112`).

### 4.3 Phase 2: BSRAM saves over an OCRAM mount slot

```
MISTER_OCRAM_SECTOR_SLOT=1  MISTER_OCRAM_SECTOR_FRAME=128  MISTER_OCRAM_BLKSZ=2
MISTER_OCRAM_MOUNT0_SLOT=0  MISTER_OCRAM_MOUNT_FRAME=128
```

- **Fit to the contract.** The save FSM asks for one 512-byte block per request with no `sd_blk_cnt`
  (`S/SNES.sv:1196-1233`): the mount-slot contract (`F/docs/OCRAM_MAILBOX.md:463-494`). BSRAM port B answers in one
  registered stage, which meets "the word within GAP - 1 cycles" at the default GAP 2.
- **Hook.** `lw_save_mux #(.SAVE(0))` between `hps_io` slot 0 and BSRAM port B, wired as `P/PSX.sv:1072-1091`:
  `core_addr[7:0]` for `sd_buff_addr`, `core_write & core_ack` for `sd_buff_wr & sd_ack`, `core_din` = port B's `q`.
- **The SECTOR tier has no client here.** Mount slots need it (`ocram_mount_needs_MISTER_OCRAM_SECTOR_SLOT`,
  `F/sys/hps_io.sv:400-408`). Declare it on slot 1, above `VDNUM` 1, with no `lw_blk_mux`: the only guard against a tier
  slot above `VDNUM` is under `MISTER_DISABLE_SPI_BLK` (`F/sys/hps_io.sv:481-484`), which is not set (INFERRED legal).
  If `tb/static.sh` or the bench refuses it, raise `VDNUM` to 2 with an `lw_blk_mux` whose `core_req` is 0.
- **Not chosen:** MSU-1 audio as the SECTOR primary. It would change the host protocol and cut a stock host off.
- **Order.** The host mounts the save while the download is still up (the core samples `img_mounted` only then,
  `S/SNES.sv:1192`). With 3ac236a the first automatic read starts when the RAM clear ends. The bind must be up by then,
  or SPI serves it: a dropped bind returns the slot to SPI with the request standing.
- **Evidence.** PSX proved mount slots at BLKSZ 3, 256-word frames (a memory-card save written to the SD card,
  2026-12-08). BLKSZ 2, 128 words, slot 0 has run nowhere.

### 4.4 Host-Main dependencies

| # | needs | state |
|---|---|---|
| H1 | LW PAD stores for five pads and stick 0/1 | pads served for NES and PSX; five pads and gun aim unexercised |
| H2 | OCRAM hello, RUN, OSD ring | used with PSX |
| H3 | downloads over ring 1 for every SNES index, including the index-2 MSU sector stream, and the order rule (wait for `C_IDX[1]` before the next link word, `F/docs/OCRAM_MAILBOX.md:543-544`) between ring sectors and link `CD_GET` polls. **On a session drop during an LFRAME, the host sends the whole file again over SPI from its start** (INFERRED requirement: the fabric only drops the select and discards the rest of the record, `F/docs/OCRAM_MAILBOX.md:523-524`; this core has no `ioctl_wait` and no length check, so a short download otherwise runs a truncated ROM) | unproven on hardware for any core; the resend is not shown anywhere (7.2 step 3 tests it) |
| H4 | mount bind on slot 0, BLKSZ 2, 128-word frames, in place before the first read (4.3) | new geometry |
| H5 | MSU data clear of the framebuffer. The need is shown on the board: `fb0` covers core `[0x2000_1000, 0x2080_0000)` (`B/bench-log.md:84-86`; 2.6). **(a, the plan)** on this board the host sends the MSU base word (`S/rtl/hps_ext.v:166`) as core `0x2200_0000`, above the 32 MB framebuffer reservation, and writes at CPU = core + `0x8000_0000` with the core's 8 MB skip applied as stock, so data starts at core `0x2280_0000` and has 464 MB below the savestates (COMPUTED; the DE10 has 490 MB). No RTL change. A base of `0x2080_0000` would keep 488 MB but leans on `fb0` staying 8 MB. **(b)** a host or device-tree change that keeps `fb0` and the scan-out `BASE` out of CPU `[0xA060_0000, 0xC000_0000)` while this core is loaded | new. What the host sends today is not recorded; T18's diagnostic build reads `msu_data_base` back |
| H6 | (optional) load the PAL image when the header says PAL | new, optional |
| H7 | savestate slots through the `SS` field's DDR mapping | used with PSX |
| H8 | a host setting, per tier, that forces the SPI path: leaves the PAD enable unstored, never raises OCRAM RUN (OSD and downloads then go over the link), or sends downloads over the link instead of ring 1 with RUN up | not documented in `F/docs/LW_BRIDGE.md` or `F/docs/OCRAM_MAILBOX.md`; its state in the host Main is unknown (owner to say). Without it, T16 builds one SPI-reference image without `MISTER_LW_PAD` and `MISTER_OCRAM_FIO` (owner approval) |

No dependency blocks bring-up: with no `MISTER_DISABLE_SPI_*`, a host that touches neither LW nor OCRAM drives every
function over the pair link as stock (`F/docs/LW_BRIDGE.md:12-14`, `F/docs/OCRAM_MAILBOX.md:27-28`). H5 blocks only
MSU-1 data titles. H8 blocks nothing but the tests of the fallbacks. A download frame cut short ends the download
short at the core; what happens next is the host's (H3). The core resets and clears on each cart download, so a full
resend is safe (INFERRED until 7.2 step 3 shows it).

## 5. Fit, timing, `sys/`, Quartus Pro

### 5.1 `sys/`

The core's `sys/` is content-identical to Template_MiSTer 19e89ce with no SNES-local edit (recon; 25 files differ by
line endings only). **Replace `sys/` wholesale with the framework's at 8b290c9**, as NES and PSX did. `hps_io` keeps
`WIDE` and `EXT_BUS` (`F/sys/hps_io.sv:68`, `:236`). `emu_ports.vh` only adds ports. `pll_cfg`, `pll_hdmi`, `sys_top.v`
and `sysmem` are replaced by the shell. No conflict.

### 5.2 Expected fit (COMPUTED from `D10/` and the NES and PSX DE25 fits; not a compile)

| | DE10 (5CSEBA6U23I7), fitted | DE25 (A5EB013BB23BE4SCS), expected |
|---|---|---|
| logic | 35,076 of 41,910 ALMs (84 %); emu alone 27,774 | emu (27,774 - 467 for `pll_cfg`) x 1.09 = about 29,800; shell with OCRAM about 10,500; **about 40,300 of 46,800 (86 %)** |
| block RAM | 547 of 553 M10K (99 %) | emu about 257, shell about 61: **about 318 of 358 M20K (89 %)** |
| DSP | 61 of 112 | under 70 of 188 |
| PLLs | | 4 of 11, the Template layout |

- The 1.09 ALM ratio is NES's (22,930 DE10 emu ALMs to 25,014 on the DE25). PSX fitted and met timing at 95 % ALMs and
  317 M20K, so 86 % and 89 % are inside what this device has closed.
- **M20K is the tight resource.** By geometry (16 Kbit per block at x8): BSRAM 128, VRAM 32, ARAM 32, DSPn ROMs 19,
  video_mixer 14, the rest about 32, including the extra copies of 5.3 (+4).
- Coprocessors total about 13,300 DE10 ALMs: SPC7110 3,801, CX4 2,663, SA-1 2,584, GSU 1,832, DLH 1,114, S-DD1 794,
  BS-X 464.

### 5.3 Quartus Prime Pro replacements

Agilex 5 has no `altsyncram`, `altdpram`, `altddio`, `altera_pll`, no M10K and no true dual-port RAM on two clocks
(`F/docs/DE25.md:125-133`). VHDL has no preprocessor, so DE25 forms are separate files with the DE10 entity names,
listed in `de25/files_de25.qip` in place of the DE10 files, as PSX's `psx_ram_a5` is.

**RAM forms**, in `de25/rtl/snes_ram_a5.vhd` (the entities of `S/rtl/bram.vhd`, `mlab.vhd` and `cx4cache.vhd`,
dispatching on their generics) and `snes_ram_a5.sv` (the inferred cores). Every form is inferred, and its RTL states the
DE10's read-during-write answer: same-port new data (`S/rtl/bram.vhd:86`, `:209-210`, `:304-305`).

| form | sites | DE25 shape | M20K |
|---|---|---|---|
| F1 single port, optional init | PPU HOAM (`PPU.vhd:1560`), SA-1 IRAM (`SA1.vhd:652`), DSPn ROMs (`DSPn.vhd:490`, `:503`, with .mif), CX4 DATA_ROM (`CX4.vhd:1422`, .mif, on `not CLK`) | one clock, new-data bypass | as DE10 geometry |
| F2 equal-width dual port, one clock | VRAM x2 (`S/SNES.sv:801`, `:819`), CGRAM, SPR_BUF, DSP REGRAM, BRR_BUF, DSPn DATA_RAML/H | inferred true dual-port, no clock enable, no byte enable | 32 + small |
| F3 mixed width 8/16 | BSRAM (`S/SNES.sv:861`), ARAM (`:837`) | two byte lanes of F2; the wide port writes both, the narrow port one lane, with a read mux on the registered `a[0]` | 128, 32 |
| F4 mixed width 16/32 | OAM (`PPU.vhd:1543`) | two 16-bit lanes of F2 | 1-2 |
| F5 dual-read ROM with init | BS-X CH_DATA (`BSX_BS.vhd:105`) | two F1 ROMs of the same .mif | 2 |
| F6 one writer, read on both edges | GSU CACHE (`GSU.vhd:608`; port A never writes, `:622-624`) | two simple dual-port copies written on `CLK`: copy A read on `not CLK`, copy B read on `CLK` with same-port new data | 2 |
| F7 two writers on opposite edges | CX4 DATA_RAM (`CX4.vhd:1435`; both ports write, `:1429`, `:1434`) | two simple dual-port copies on a 2x clock: one write port that takes port A at the falling-edge instant and port B at the rising-edge instant; each copy read with a read enable at its own instant; new-data bypass | 4 |
| F8 MLAB, asynchronous read | PPU RANGE_TBL (`mlab`, `PPU.vhd:1571`), CX4 CACHEL/H (`cx4cache`, `CX4.vhd:1524`, `:1534`) | inferred MLAB with asynchronous read | 0 |

- **F7's 2x clock is `CLK_VIDEO`** (PLL output 1, 0 ps): its rising edges fall on both edges of `clk_sys`. The phase bit
  comes from a `clk_sys` toggle sampled on the 2x clock. The DE10's timing is kept exactly: addresses still launch at a
  `clk_sys` rising edge and are taken half a `clk_sys` later; port A's data is still out half a cycle before its user.
  No assumption that the two ports never write together.
- **F7's plumbing** is the only DE10 text change in VHDL: `dpram_difclk` gains `clock2x : in std_logic := '0'`
  (`S/rtl/bram.vhd`, ignored there), `CX4.vhd` and `CX4Map.vhd` gain a defaulted `CLK2X` port, and `S/rtl/main.v` passes
  it under `` `ifdef MISTER_DE25 ``. The DE10 netlist is unchanged (an unused input).
- **F6 needs no new port.**
- **Mixed-port read-during-write** (one port writes the word the other reads in the same clock) is "don't care" in the
  DE10's megafunction settings. Task T08 lists, per F2/F3/F4 site, whether the core can reach that collision while it
  runs (VRAM, BSRAM, ARAM and CGRAM port B are reset-time fills or HPS save traffic; OAM, SPR_BUF, REGRAM, BRR_BUF and
  DSPn RAMs are to be read). A reachable site gets an explicit old-data form, the Cyclone V block's silicon answer
  (INFERRED), and a note.
- **`SNES.sdc:3-12`** made the inverted-clock RAM paths asynchronous, so the DE10 never timed them. Here they are timed:
  half a `clk_sys` (23.28 ns) into F1-on-`not CLK`, F6 and F7.

**Mixed-port read-during-write, per site** (T08; lines of this branch at d22e43c, read, not simulated in the core).
"Old data" is built in logic around a don't-care array (deferred write plus forwarding, `snes_a5_tdp` with `OLD=1`):
Quartus Prime Pro refuses old-data mixed-port read-during-write on a true dual-port M20K (messages 16338, 23309,
23865 of 26.3). Both ports writing one word in one clock: port B's word lands (the DE10 leaves it undefined).

| site | form | can the running core read a word the other port writes in that clock? | DE25 |
|---|---|---|---|
| VRAM x2 (`SNES.sv:826`, `:844`) | F2 | no: port B writes only the clear fill (`clearing_ram`), core held in reset (`SNES.sv:136`, `:663-681`) | don't care |
| CGRAM (`PPU.vhd:348`) | F2 | no: port B writes only while `RST_N = '0'` | don't care |
| SPR_BUF (`PPU.vhd:1858`) | F2 | no: A writes at H 273 and later (OBJ_FETCH 272-339, `PPU_PKG.vhd:85-86`; `PPU.vhd:949`, `:1810`, `:1838-1851`), B's read is used only in SPR_GET_PIXEL, H 16-271 (`PPU_PKG.vhd:72-73`; `PPU.vhd:913`, `:1881`) | don't care |
| DSP REGRAM (`DSP.vhd:300`) | F2 | yes: at SUBSTEP 3 `REGN_RD = REGN_WR` (`DSP.vhd:344-360`, write `:294-297`), and the substep-0 ENVX/OUTX writes. The collided `q_b` lasts one clock and its users sample on CE edges at least 5 clocks apart (`DSP_PKG.vhd:8-11`): harmless either way, old data is cheap | old data |
| DSP BRR_BUF (`DSP.vhd:574`) | F2 | yes (INFERRED, by reading): the BRR decode writes (`DSP.vhd:590-688`) and the Gaussian reads (`:984-986`, `:1156-1178`) are not kept apart | old data |
| DSPn DATA_RAML/H (`DSPn.vhd:519`, `:532`) | F2 | yes: idle, port B's address is A's or 0x40 (`DSPn.vhd:509-511`), and `K <= DATA_RAM_Q_B` (`:346`) | old data |
| UART buffers (`miracle.sv:131`, `:144`; `sni.sv:92`) | F2 | no: the units are held off on the DE25 | don't care |
| ARAM (`SNES.sv:862`) | F3 | no: port B is `spc_download` and the clear fill, both with the core in reset | don't care |
| BSRAM (`SNES.sv:886`) | F3 | yes: a save reads port B (`sys/hps_io.sv:931-933`) while the running core writes port A | old data |
| OAM (`PPU.vhd:1543`) | F4 | yes: `address_b = OAM_A(7 downto 1)`, the word A writes | old data |
| RANGE_TBL (`PPU.vhd:1571`, F8) | F8 | one port pair, writes and reads one address: MLAB, `CONSTRAINED_DONT_CARE` as on the DE10 | as DE10 |

The table is `KNOWN` in `tb/de25/snes_ram_sites.py`, which cross-checks it against `old_for` in `snes_ram_a5.vhd`.

**Why not the framework's `de25/rtl/ram_a5.*`.** `F/de25/README.md:206` points a port at them, and they define the
same entity names as `S/rtl/bram.vhd` (`spram`, `spram_sz`, `dpram`, `dpram_dif`, `dpram_difclk`; `S/rtl/bram.vhd:11`,
`:49`, `:111`, `:153`, `:247`). They do not fit this core (`F/de25/rtl/ram_a5.sv:21-40`): same-port
read-during-write is DONT_CARE in `a5_spram_sz` where the DE10 answers with new data; `a5_dpram_dif` refuses unequal
widths (BSRAM and ARAM are 8/16, OAM 16/32); `a5_dpram_difclk` is write-on-A, read-on-B only (CX4 DATA_RAM writes on
both ports, GSU CACHE reads on both). So `de25/files_de25.qip` lists `snes_ram_a5.*` and **does not list
`de25/rtl/ram_a5.*`**, as PSX's lists `psx_ram_a5.*` (`P/de25/files_de25.qip:6-18`). Listing both would put duplicate
entities in library `work`. T02 still copies the framework's two files, so `de25/` diffs clean against `F/`.

**Megafunctions.** `lint-a5.sh` does not flag these; none has been compiled in a DE25 core. Default: replace, as PSX
did, in `de25/rtl/snes_mf_a5.*` under the wrapper's own entity or module name.

| megafunction | site | replacement | must match |
|---|---|---|---|
| `dcfifo` 1024x32, both clocks `clk_sys` | `msu_fifo.v:19` | inferred single-clock show-ahead FIFO | data order, no overrun; flag latency need not match: `playing` (`msu_audio.v:200`) already depends on host timing |
| `scfifo` 32x8 | `SPC7110_FIFO.vhd:95` | inferred FIFO | every flag and output, cycle for cycle against Intel's model |
| `lpm_mult` 16x16 | `SA1MULT.vhd:77` (signed), `SPC7110_MULDIV.vhd:42` (unsigned), `:103` (signed) | inferred `*` | result and latency |
| `LPM_DIVIDE` 32/16, `lpm_pipeline 8` | `SPC7110_MULDIV.vhd:171` (unsigned, remainder positive), `:242` | inferred 8-stage divider | quotient, remainder, divide by zero, exactly 8 cycles |
| `altera_pll`, `pll_cfg` | `S/rtl/pll*`, `S/SNES.sv:90-131` | `de25/rtl/pll.sv` (four outputs and `por`, as `N/de25/rtl/pll.sv`); `pll_cfg` under `` `ifndef `` | |
| `altddio_out` | `S/rtl/sdram.sv:527` | 2.3 | |

**Initial values inside `always` blocks** (Warning 16754; module scope under `` `ifdef MISTER_DE25 ``, DE10 text under
`` `ifndef ``; VERIFIED list): `S/SNES.sv:363`, `:418-419`, `:1201` (and `old_clearing` after 3ac236a), `:1247`;
`S/rtl/hps_ext.v:62`, `:111-115`; `S/rtl/savestate_ui.sv:42`; `S/rtl/sdram.sv:85-86`, `:505`. `S/SNES.sv:105-106` goes
with `pll_cfg`. `lint-a5.sh --strict` is the list of record.

**Project.** `SNES_DE25.qpf`/`.qsf` from `N/NES_DE25.qsf` (top `de25_top`, baseline and pin tcl, `SDC_FILE de25/de25.sdc`
before every `IP_FILE`, the four PLL sites of the Template layout, `VERILOG_INPUT_VERSION SYSTEMVERILOG_2005`).
`de25/files_de25.qip`: `S/files.qip` and its three sub-qips flattened, packages first, `-library work` on every VHDL
file. `SNES.qsf` and `SNES_Q13.*` stay for the DE10.

### 5.4 Timing constraints: `SNES_DE25.sdc`

Clocks by name `*|emu|pll|pll_core|de25_pll_core_outclk{0,1,2,3}`, each collection checked, a `critical_warning` when
empty (the pattern of `N/NES_DE25.sdc`).

| path | DE10 (`S/SNES.sdc`) | DE25 |
|---|---|---|
| core to SDRAM request | `set_max_delay 20` (`:15-35`) | **no exception**: 1 `clk_mem`. Multicycle 2 only for launch registers task T14b proves stable |
| SDRAM to core, ch0 (`rbuf`, `data_read0_new`, `dout_buf[0]`, `word[0]`) | `set_max_delay 23` (`:37-40`) | **no exception** on `data_read0_new`, `dout_buf[0]`, `word[0]`: 1 `clk_mem`, the time an M8 consumer has (2.4). `rbuf` alone: `-start -setup 2`, `-hold 1` to `clk_sys` (fit 2's ruling, `de25/ROUTEA-NOTES.md`; within the DE10's 23 ns). A 2-clock multicycle on the others exists only under S-A2, or per consumer, to registers T14a shows never latch before M12 |
| SDRAM to core, ch1 (`dout_buf[1]`, `word[1]`) | the same 23 ns | `set_multicycle_path -start -setup 2`, `-hold 1` to `clk_sys`: it loads at M8 and is first used at M12 (T14a confirms per consumer) |
| `clk_sys` to `ddram`, `sdram_download_*` | synchronous, 1 `clk_mem` | the same, no exception. Under S-A' only: 2.4's three items |
| inverted-clock RAMs | asynchronous groups (`:3-12`) | timed; multicycle 2 on the 2x clock only for F7's port B side, whose enables fall every second edge |
| `sdram_download_*` to main, `en216p` | false paths (`:42`, `:46`) | the same |
| `locked` to `sdram_init_sr[0]` | | false path |

The framework's rule holds: no failing path may start or end in `lw_*`, `hps_lw_*` or `ocram_*` logic
(`F/docs/LW_BRIDGE.md:119-131`, `F/docs/OCRAM_MAILBOX.md:564-568`).

Evidence for the frequencies themselves: NES on this device closes `clk85` at +4.830 ns and `clk` at +5.953 ns
(`N/output_files/NES_DE25.sta.summary`). The risk is not the frequency: it is the request and ch0 return paths (2.4),
the half-cycle RAM paths now timed, and congestion near 89 % M20K.

### 5.5 Fit levers and the fallback

All off for fit 1; each a one-line qsf macro, in this order:

| # | lever | saves (ESTIMATED) | costs |
|---|---|---|---|
| 1 | `MISTER_DISABLE_ADAPTIVE`, `MISTER_DISABLE_DOWNSCALE`, `MISTER_DISABLE_VGA_SCALER`, `MISTER_DISABLE_YC` (shell; PSX sets them) | hundreds of ALMs | scaler options |
| 2 | `CONF_STR_BRAM(1)` | about 350 ALMs for a few RAM blocks | M20K, the scarcer resource |
| 3 | `SNES_DE25_NO_HQ2X`: `video_mixer`'s `hq2x` input tied 0 and the OSD entry hidden | about 650 ALMs, about 9 M20K | the HQ2x option |
| 4 | `SNES_DE25_NO_CHEATS`: GameGenie out | 824 DE10 ALMs | cheats |
| 5 | `MISTER_DISABLE_SPI_PAD`/`_OSD`/`_BLK` | 36-85 ALMs each | the stock-host fallback |

**Reduced-coprocessor revision: not planned.** Trigger: fit 1 with levers 1-3 above 95 % ALMs, or timing not met after
two seeds with the failing paths inside coprocessor logic. Then one extra revision `SNES_B_DE25` through the `USE_*`
parameters (`S/rtl/main.v:146-156`) carries SPC7110, S-DD1 and BS-X (about 5,060 DE10 ALMs), and the main image drops
those three. BSRAM stays 256 KB in both: halving it would save 64 M20K but is a behaviour change.

## 6. Work breakdown

Model tier: **S** = sonnet (mechanical), **O** = opus (RTL, verification). **Build** = a Quartus run: owner approval
each time, through `de25/tools/build.sh` and its two build slots (never more than two at once on this machine;
`/mnt/source/de25-bench/run-queue.sh`). **Board** = the bench DE25 (ask first). Simulators: Icarus Verilog and
Verilator in `/mnt/source/tools/oss-cad-suite`, GHDL at `/usr/bin/ghdl`. Intel's `altera_mf.v` and `220model.v` are
passed by path and never committed. Nothing is pushed or released without the owner.

Every task ends with `de25/tools/lint-a5.sh` clean for the files it touched, and with the DE10 text unchanged outside
`MISTER_DE25` guards unless the task says otherwise. **The DE10-same check is `tb/de25/snes_de10_same.sh <T01 head>`**,
written in T02: the framework's `tb/de25/de10_same.sh` with `':!sys'` added to the pathspec at its line 17 and T01's
head as the default `BASE`. The framework's script does not run here as it stands: its default base, fcdd6ff
(`F/tb/de25/de10_same.sh:13`), is a Template commit and not an object in this repository, and it checks every changed
Verilog file outside `de25/`, `sys/de25/` and `tb/` (`:17`), which after T02 includes the whole of `sys/` (143 Template
commits touch `sys/` between 19e89ce and 8b290c9, most of them outside `MISTER_DE25` guards). DE10 equivalence of
`sys/` is the framework's to show (`tb/offstate.sh`, run in T02). VHDL has no preprocessor: the three VHDL edits are
checked by T09's GHDL defaulted-port diff.

| ID | task | tier | Build | Board | after |
|---|---|---|---|---|---|
| T00 | commit this file | S | | | |
| T01 | base hygiene, cherry-pick 3ac236a | S | | | T00 |
| T02 | framework sync (8b290c9), the DE10-same wrapper | S | | | T01 |
| T03 | SDRAM datasheet figures | S | | | |
| T04 | `rtl/sdram.sv` DE25 form and its equivalence bench | O | | | T01 |
| T14a | SDRAM crossing audit: capture edges, request spacing, crossing list | O | | | T01 |
| T05 | SNES-controller tester (MemTest branch) and its simulation | O | | | T04, T03 |
| T06 | tester phase sweep and warm soak | S | 7-11 | yes | T05 |
| T07 | project scaffold, PLL wrapper, `core_mhz` | S | | | T02 |
| T08 | RAM forms F1-F5, F8 and their bench | O | | | T02 |
| T09 | two-edge RAMs F6, F7 and the 2x-clock plumbing | O | | | T08 |
| T10 | megafunction replacements and their benches | O | | | T02 |
| T11 | legality pass | S | | | T07-T10 |
| T12 | `SNES.sv` DE25 wiring, `CONF_STR`, phase-1 tiers, download bench | O | | | T04, T07 |
| T13 | `SNES_DE25.sdc` | O | | | T09, T12, T14a |
| T15 | fit 1, all coprocessors | O | 1-2 | | T06, T11, T13 |
| T14b | request-path launch audit (only if T15 fails there) | O | | | T15 |
| T15b | refit after T14b or a change of split (only if T15 fails) | O | 1-2 | | T14b |
| T16 | board bring-up, coprocessor matrix, SPI saves, savestates | O | 0-3 | yes | T15 (T15b if it ran) |
| T17 | phase 2: BSRAM saves on a mount slot | O | 1 | yes | T16 |
| T18 | measurements: refresh count, DDRAM wait, download CRC, MSU base | O | 1 | yes | T16 |
| T16b | MSU-1, download fault test, soak | O | | yes | T16, T18 |
| T19 | PAL image | S | 2-3 | yes | T16 |
| T20 | merge the four upstream commits, regression | S | 1 | yes | T16 |
| T21 | README section, release candidate, both images | S | 1 (PAL at the release head) | | T16b, T17-T20 |

T03, T04, T14a, T07, T08 and T10 can start together once T01 and T02 are in. T06 does not gate T07-T12: it gates fit 1
(T15) and, if phase B fails, the controller's final form (edit #8). T06's builds are the only Quartus runs before fit 1.

**T00 Commit this file.** `de25/SPEC.md` alone, on `de25-snes` at c61bfd4, message "de25: SNES port design and
specification". Done with revision 2. Worker agents on other worktrees (the PAL branch, the MemTest tester) read it
from the branch.

**T01 Base hygiene.** In: `de25-snes` at T00. Do: add `/gen/ /dni/ /qdb/ /tmp-clearbox/ /.quartus-run/` to the root
`.gitignore` (NES committed build output without them); `git cherry-pick 3ac236a`. Out: two commits. Accept: `git diff
c61bfd4 --stat` shows `de25/SPEC.md`, `.gitignore` and `SNES.sv` (+35/-9) only.

**T02 Framework sync.** In: `F/` at 8b290c9. Do: copy `sys/` wholesale, `de25/` less the Template's core files
(`core_mhz`, `files_de25.qip`, `rtl/pll.sv`), `docs/DE25*.md`, `docs/LW_BRIDGE.md`, `docs/OCRAM_MAILBOX.md`, `tb/`; keep
`de25/SPEC.md`. One commit, "sys, de25: framework (Template de25-framework 8b290c9)". Then `tb/de25/snes_de10_same.sh`
(this section's preamble) as its own commit. Accept: `diff -rq` against `F/` is empty for the copied paths;
`tb/static.sh` and `tb/offstate.sh` pass; `tb/de25/snes_de10_same.sh <T01 head>` runs and reports no shared Verilog
file changed.

**T03 Datasheet figures.** Do: read the IS42VM16320G data sheet for the -6 grade: tRRD, tRC, tRFC, tRAS, tRP, tRCD,
tWR/tDPL, tAC, tOH, tLZ and tHZ at CL2 and CL3, tIS/tIH, refresh period, extended-mode defaults; the read timing
diagram (from which edge tAC counts, 2.2); and whether auto-precharge honours tRAS (lockout) or the user must. Out: the
table of 2.2 with page citations in place of UNVERIFIED, and the same values as the simulation model's parameters.
Accept: every figure cited. No project detail goes into any request.

**T04 `rtl/sdram.sv` DE25 form.** In: 2.3. Files: `rtl/sdram.sv`; `tb/de25/snes_sdram.sh`, `snes_sdram_tb.sv`, a model
from `B/nesctl-tester/sdr_model.sv` with a tRRD counter and a `NO_TRAS_LOCKOUT` switch. Accept:
(a) with `MISTER_DE25` undefined the token stream is the base's;
(b) DE10 text against DE25 text on one stimulus of at least 10^6 requests (random, plus SNES-shaped: paired ch0/ch1,
read-plus-write pairs, SA-1 cadence, refresh windows, SNI, download with 3ac236a's cadence): every `SDRAM_*` pin,
`dout0`, `dout1`, `sni_dout` and `sni_ready` equal in every `clk_mem` cycle, as `P/tb/de25/psx_sdram.sh` does for PSX;
(c) init completes from an `init` pulse with every register starting X;
(d) the model counts no tRCD, tRP, tRC or tRFC violation and reports the tRRD count; with `NO_TRAS_LOCKOUT` it counts
every READ or WRITE with auto-precharge whose internal precharge would start before tRAS, so the report says how often
the schedule depends on lockout (expected: every access);
(e) S-B arm, behind a bench-only define: registered strobes give `dout0`/`dout1` equal at every `clk_sys` edge;
(f) late-ch1 arm (`SNES_DE25_CH1_LATE`): `dout0` equal at every `clk_sys` edge, `dout1` and `WRAM_Q` equal at every
`clk_sys` edge from M12 of each ch1 read, written data equal at the end, tRRD count 0 under T14a's spacing;
(g) S-A2 arm: the same comparison, plus an assertion that nothing `dout0` depends on changes in the two `clk_mem`
before any `clk_sys` rising edge;
(h) per ch0 read, the bench logs the `clk_mem` edges at which `rbuf`, `data_read0_new` and `dout_buf[0]` change, for
the DE10 text and each arm: the evidence for 2.4's table.
Arms (f) and (g) are written now and built into the core only if chosen.

**T14a SDRAM crossing audit.** No build. In: T01's tree. Do, by reading, and by GHDL simulation of a chip where
reading does not settle it:
(1) for each `ROM_Q` and `WRAM_Q` consumer (S-CPU, SA-1, GSU, CX4, S-DD1, SPC7110, DSPn and DLH, OBC1, BS-X, Sufami
Turbo, the savestate handler), the first `clk_sys` edge, and its polarity, at which it latches after the request edge,
at normal speed and with each Turbo option;
(2) per mapper, the smallest spacing between ch0 requests, between ch1 requests, and from a paired request to the next
ch0 request; whether any request rises on a falling `clk_sys` edge;
(3) every `clk_sys`-to-`clk_mem` and `clk_mem`-to-`clk_sys` register transfer in the core, with endpoint counts:
`sdram`, `ddram` (`S/rtl/ddram.sv:84-135`), `sdram_download_*` (`S/SNES.sv:733-738` and its form after 3ac236a).
Out: `de25/SDRAM-AUDIT.md`; the M8-consumer list for T13; yes or no on late-ch1's two conditions (2.5); the crossing
list S-A' needs (2.4). Accept: every row cites lines or a waveform; a GHDL bench of SA-1 shows its M8 latch.

**T05 Tester.** In: T04's file, 2.5. Files (MemTest_MiSTer, branch `de25-memtest-snesctl`): `rtl/sdram_snes.sv`,
`rtl/tester_snes.sv`, `memtest.sv`, `memtest_DE25.qsf`, `de25/core_mhz`, `de25/files_de25.qip`; simulation in
`B/snesctl-tester/`. Accept: phases A-D pass in simulation at model phases of 180, 225 and 270 degrees; the tester
flags an injected 1-clock tRCD, a stuck DQ bit, a starved row, and a model phase outside the model's window on each
side; `lint-a5.sh --strict` clean.

**T06 Tester sweep.** Builds: seven (2.5's first seven phases), then up to four more outward, from worktrees
`/mnt/source/wt-memtest-snes-ph<ps>`, two at a time, one approval each. Board: 10 minutes a phase; then the warm soak
of 2.5 (60 minutes at the chosen phase, 10 minutes next to each edge); screenshots as `B/nesctl-sweep-20261207/`. 180
and 225 degrees are measured here with this controller, not taken from NES's runs. Out:
`B/snesctl-sweep-<date>/RESULTS.md` with L, U, which edge moved warm, and the phase for `de25/core_mhz`. Accept: 2.5's
pass rule. A fail routes to 2.5's "if" branches, and to the owner.

**T07 Scaffold.** Files: `SNES_DE25.qpf`, `SNES_DE25.qsf` (5.3, macros of 4.2, levers of 5.5 commented),
`de25/files_de25.qip`, `de25/core_mhz` (3.2), `de25/rtl/pll.sv`. Accept: `lint-a5.sh --allow-missing` resolves the file
list and passes checks (S) and (W); `de25/files_de25.qip` does not list `de25/rtl/ram_a5.vhd` or `ram_a5.sv` (5.3).

**T08 RAM forms.** In: 5.3. Files: `de25/rtl/snes_ram_a5.vhd`, `snes_ram_a5.sv`; `tb/de25/snes_ram.sh`,
`snes_ram_tb.sv`, `snes_ram_sites.py`. The framework's `ram_a5.*` is not used, for 5.3's three reasons, and the file
header says so. Accept: each form against Intel's `altsyncram`/`altdpram` models, at least 500,000 compares a form, no
mismatch, same-port read-during-write included; the site checker maps all 19 instance sites to a form and fails on an
unknown one; the mixed-port table of 5.3 is filled in, with the lines read; the qip check of T07 still holds.

**T09 Two-edge RAMs.** Files: `de25/rtl/snes_ram_a5.*` (F6, F7), `rtl/bram.vhd`, `rtl/chip/CX4/CX4.vhd`,
`rtl/chip/CX4/CX4Map.vhd`, `rtl/main.v`; bench in `tb/de25/`. Accept: F6 and F7 against Intel's two-clock true
dual-port model with `clock0 = not clock1`, at least 10^6 compares with random traffic and forced collisions (same-port,
cross-port half a cycle apart, both ports writing one address): `q_a` equal at every falling edge and `q_b` at every
rising edge of the 1x clock; GHDL analyses the DE10 and DE25 file sets; the DE10 VHDL diff is defaulted ports only.

**T10 Megafunctions.** Files: `de25/rtl/snes_mf_a5.vhd`/`.sv` (DE25 `msu_fifo`, `SPC7110_FIFO`, `SA1MULT`,
`SPC7110_MULDIV` units). Accept: 5.3's "must match" column against `altera_mf.v` and `220model.v`, at least 10^6 vectors
each with corners (divide by zero, most-negative operands, FIFO full and empty).

**T11 Legality.** Do: the 16754 sites of 5.3, nets declared before use, procedurally driven `wire` to `logic`, package
imports, VHDL `when others`. Accept: `lint-a5.sh --strict` reports nothing for the core; `tb/de25/snes_de10_same.sh`
passes for every touched Verilog file.

**T12 Top-level wiring.** Files: `SNES.sv`. Do: `pll` with four outputs and no `pll_cfg`; `sdram` `clk_ph` and
`sdram_init`; `CLK2X`; `CONF_STR` (4.2); SNAC, Piano and UART off; `ddram` tie-off; nothing else. Accept:
`tb/de25/snes_de10_same.sh`; the framework's download bench `tb/fio_tb.sv` (its macros, `F/tb/fio_tb.sv:31`) with
`FIO_TB_WIDE=1`, `FIO_TB_GAP=4` and `6`, and `FIO_TB_SYS_HP_PS=23280` (21.477 MHz; the bench's default is 33.8688
MHz), driving the patched download path of `SNES.sv` and T04's controller against T04's model: no word lost, REFRESH to
ACTIVE never under T03's tRFC.

**T13 SDC.** Files: `SNES_DE25.sdc`. In: 5.4 and T14a's lists. Accept: 5.4; no multicycle reaches a `dout0` source;
every collection non-empty in fit 1's log.

**T15 Fit 1.** Build: one (a second with another seed only if timing misses). Accept: no Info 276007 (a RAM turned to
registers); `.fwdref.txt`, `.powerup.txt`, `.lint.txt` clean; HPS IO hash `DF9589F2...`; all `SDRAM_*` on I/O
registers; resources against 5.2; timing met, or the failing paths classified: request path to T14b; ch0 return path
to S-A2 (risk R14); LW/OCRAM paths block. Out: the reports' summary appended to this file.

**T14b Launch audit (conditional).** In: fit 1's failing request paths, T14a's audit. Do: per mapper, by simulation of
that chip (GHDL) or by reading, list the launch registers that can change on a request edge. Out: the exception list
for T13 and a recommendation among S-A with exceptions, S-B, S-A2, S-A'. Accept: each exception cites the lines that
keep its launch register still.

**T15b Refit (conditional).** After T14b's exception list or a change of split. Builds: one or two, one approval each.
Accept: T15's. Under S-A' also: the number of `clk_sys`-to-`clk_mem` endpoints that received hold padding and the ALM
use after it, recorded as acceptance figures (2.4).

**T16 Bring-up.** Section 7.2, steps 1-6, and step 7's phase-1 half: SPI battery saves and savestates. Out:
`B/bench-log.md` entries. Builds: up to two for a phase either side of the chosen one if step 3 fails; one more, only
if the host Main has no H8 switch: the SPI-reference image `SNES_DE25_SPIREF` (the qsf without `MISTER_LW_PAD` and
`MISTER_OCRAM_FIO`, with T18's CRC word), used wherever 7.2 says "forced to SPI".

**T17 Phase-2 saves.** Do: 4.3; the bench first (`tb/sfeed_tb.sv` arm with slot 0, BLKSZ 2, frame 128, and the
SECTOR-above-`VDNUM` question). Accept: bench trace equals the SPI path's strobes at BSRAM port B; then one build;
board: 7.2 step 7's mount-slot half.

**T18 Measurements.** One diagnostic build (`SNES_DE25_DIAG`: sticky `locked` loss, minimum refreshes per 64 ms,
longest `DDRAM` wait, `msu_data_base` as received, and a CRC-32 over cart SDRAM ch0 from byte 0 to the ROM size, run
while the core is held in reset after a download; all readable over LW as PSX's debug words were). Board: 7.2 step 8.
Out: figures in `B/`; a yes/no on the MSU prefetch remedy (2.6) and on risk R4. Accept for the ring: for a 48 Mbit and
a 64 Mbit ROM at GAP 6, three downloads over ring 1 and three over SPI (H8, or the SPI-reference image) give one CRC
each. Until then the ring download is PROVISIONAL (4.2).

**T16b MSU-1, download faults, soak.** No build: T16's image, and T18's for the base read-back. Board: 7.2 step 9's
MSU-1 half, step 3's RUN-drop test, step 10. Accept: an audio-only title plays a track across a sector boundary, seeks
and loops with no dropout over the ring and over SPI; a data-streaming title runs 30 minutes with `fb0`/fbcon active
and no data corruption (H5); after RUN is dropped mid-download the core ends up running the whole ROM (H3), or the
failure is recorded as a host defect and downloads stay on SPI for the release; the soak is clean with the board warm.

**T19 PAL image.** Do: 3.3. One or two tester builds: 6818 ps (130 steps) at the PAL clock, and the T06 phase + 108 ps
rounded to a step if that differs by more than 2 steps; one core build. Board: 7.2 step 9's PAL half.

**T20 Upstream merge.** Merge origin/master (the four commits of section 1). One build. Board: the CX4 and PPU rows
of 7.2 again.

**T21 Release candidate.** README DE25 section (build, clocks with ppm, memory, what is dropped, what is untested).
Assets: `SNES_DE25.core.rbf`, `SNES_DE25.core.json`, `SNES_PAL_DE25.core.rbf`, `SNES_PAL_DE25.core.json`, and
`SHA256SUMS` over all four. The NTSC image is T20's build, from `de25-snes` at T20's head. The PAL image is built
again from `de25-snes-pal` rebased onto that head (its one commit on top), so it carries T20's merge: one build. Tags:
`de25-snes-YYYYMMDD` on the `de25-snes` head and `de25-snes-pal-YYYYMMDD` on the PAL commit. Menu: the card files keep
the build's names, `SNES_DE25.core.rbf` and `SNES_PAL_DE25.core.rbf` (`F/de25/README.md:149-150`); the entries read
"SNES_DE25" and "SNES_PAL_DE25" unless the owner names them otherwise (Appendix C). Tagging and publishing are the
owner's.

## 7. Risks and board test plan

### 7.1 Risks

| # | risk | sign | answer |
|---|---|---|---|
| R1 | request path does not close in 1 `clk_mem` | fit 1 setup failures from `emu|main|*` into `emu|sdram|*` | T14b, then S-B, S-A', S-C (2.4) |
| R2 | tRRD of 1 clock corrupts on the 1.8 V parts | tester phase B fails at every phase, A and C clean | datasheet (T03), then the late-ch1 schedule inside S-A (2.5, edit #8); S-C only if that also fails phase B; owner decision |
| R3 | no phase 1.5 ns from both failing edges | T06: U - L under 3.5 ns | pin-register packing (2.3 #6); more phases; CL3 only if the warm soak shows the upper edge is read setup (2.5) |
| R4 | refresh starves under SA-1 or GSU | T18's count under 8192 per 64 ms **and** tester phase D loses data inside 1 s | suppress ROM reads the mapper does not use so repeats refresh; needs its own equivalence proof |
| R5 | M20K over budget or routing congestion | fit 1 above about 95 % M20K, or no route | levers 3, then the revision of 5.5 |
| R6 | a RAM form differs from the DE10 block on a collision the core reaches | a test ROM differs; T08's table | explicit old-data form |
| R7 | F7's 2x-clock form misses half-cycle timing in CX4 | fit 1 | low risk: 23.28 ns paths the DE10 never timed. Another seed; then take port A on `clk_mem` one 4x step later (11.64 ns more for its address, 11.64 ns left for its data), which no `clk_sys` edge can see (INFERRED) |
| R8 | OCRAM download ring loses or reorders words for a core with no `ioctl_wait` | T18's CRC differs between ring and SPI; or a ROM that boots over SPI fails over the ring | raise GAP to 7; else leave downloads on SPI (remove `MISTER_OCRAM_FIO`) |
| R9 | `fb0` overlaps MSU data: shown on the board (2.6) | a data-streaming MSU-1 title corrupts, or the console text does, whenever the DE10 base is used | H5 (a): the host's base word; T16b's test with `fb0` active |
| R10 | MSU data read misses under scaler load | MSU-1 video or data streaming glitches | deeper prefetch (2.6) |
| R11 | Agilex 5 initial values | a register that should start non-zero does not | `.powerup.txt` review at T15; resets where listed |
| R12 | PAL image phase differs from the start value | PAL tester build fails at 6818 ps | the T06 phase + 108 ps; then two more phases for PAL |
| R13 | a megafunction replacement differs in a corner | SPC7110 or SA-1 title misbehaves | T10's corners; compare against Intel's model again with the failing operands |
| R14 | the ch0 return path fails at 1 `clk_mem` for an M8 consumer (SA-1 first) | fit 1 setup failures from `emu|sdram|{dout_buf[0],data_read0_new,rbuf}` into `emu|main|*` | S-A2 (2.4). Never a 2-clock exception on S-A's sources but `rbuf`'s (fit 2, `de25/ROUTEA-NOTES.md`) |
| R15 | a silicon edge of the read window drifts with temperature | T06's warm soak fails at a phase that passed cold; or errors only after long play | the pass rule's 1.5 ns from the edge as seen warm; the cold side is not testable on the bench |
| R16 | the part does not hold auto-precharge off until tRAS | T03's reading of the sheet; T04's `NO_TRAS_LOCKOUT` count | none cheap: the DE10 schedule depends on it in every access. NES's board pass is the evidence; a READ without auto-precharge plus an explicit PRECHARGE is an S-C-class rewrite |
| R17 | the host Main cannot force SPI per tier, so the fallbacks go untested | H8 unanswered | the SPI-reference build (T16) |

### 7.2 Board test plan (names only; no ROM content is kept in any repository)

Task in brackets. "Forced to SPI" means H8's host switch, or the SPI-reference image if the host has none.

1. **Clocks** [T16]. Read `locked`; count `clk_sys` against `CLK_50M` (BF23): 21.477273 MHz (21.279762 for the PAL
   image), and again with `vsync_adjust=2` trimming V16: unchanged.
2. **SDRAM** [T06, T16]. The tester at the chosen phase, 60 minutes with the board warm (T06 already did this; repeat
   after any controller change).
3. **First boot** [T16]. A plain LoROM and a plain HiROM cart: Super Mario World, The Legend of Zelda: A Link to the
   Past. Picture, sound, pads over LW, then the same forced to SPI. **Download fault** [T16b]: drop OCRAM RUN in the
   middle of a ring download of a large ROM; the host must send the whole file again over SPI and the game must run
   (H3). **Byte-exact download** [T18]: the CRC of cart SDRAM after a ring download equals the CRC after an SPI
   download, for a 48 Mbit and a 64 Mbit ROM at GAP 6.
4. **Accuracy suites** [T16] (compare each result screen against the DE10 release rbf on a DE10): blargg's SPC and DSP
   tests (`spc_dsp6`, `spc_mem_access_times`, `spc_spc`, `spc_timer`); PeterLemon's SNES CPU, PPU and chip tests;
   gilyon's 65816 and SPC700 instruction tests; undisbeliever's snes-test-roms; `cx4test`; the SNES Burn-In Test
   cartridge and the SNES Test Program (aging) images; the 240p Test Suite.
5. **Coprocessor matrix** [T16], one title each at least, an attract-mode loop and ten minutes of play:

   | chip | titles |
   |---|---|
   | DSP-1 / 1B | Super Mario Kart, Pilotwings |
   | DSP-2, DSP-3, DSP-4 | Dungeon Master, SD Gundam GX, Top Gear 3000 |
   | ST010 | F1 ROC II: Race of Champions |
   | OBC1 | Metal Combat: Falcon's Revenge |
   | S-RTC | Daikaijuu Monogatari II |
   | CX4 | Mega Man X2, Mega Man X3 |
   | S-DD1 | Star Ocean, Street Fighter Alpha 2 |
   | GSU-1 / GSU-2 | Star Fox, Stunt Race FX, Doom, Super Mario World 2: Yoshi's Island (also with SuperFX Turbo) |
   | SA-1 | Super Mario RPG, Kirby Super Star, Kirby's Dream Land 3 |
   | SPC7110 (and its RTC) | Tengai Makyou Zero, Momotarou Dentetsu Happy |
   | BS-X | the BS-X BIOS with a Satellaview pack (BS Zelda) |
   | Sufami Turbo | SD Ultra Battle (two mini-carts), Poi Poi Ninja World |
   | large and odd maps | Tales of Phantasia (ExHiROM), Star Ocean (48 Mbit), Campus Challenge '92 or PowerFest '94 (competition cart timer) |
   | raster-critical | Air Strike Patrol, RPM Racing (hi-res), Seiken Densetsu 3 (hi-res text) |

6. **Peripherals** [T16]. Multitap: Super Bomberman with four pads. Mouse: Mario Paint. Super Scope: Super Scope 6,
   Yoshi's Safari (stick aim over LW, then stick aim forced to SPI, then mouse aim, which is always on the link).
   Justifier: Lethal Enforcers. Rumble passthrough.
7. **Saves.** Phase 1 [T16]: a battery save over SPI, reset, reload (a 2 KB, an 8 KB, a 32 KB and a 256 KB cart; a
   Sufami pair); autosave on OSD open; savestates: four slots, save and load in SA-1, GSU, CX4 and DSP titles, with
   `boot1.rom` present. Phase 2 [T17]: the same battery saves over the mount slot, and again forced to SPI.
8. **Measurements** [T18]: refreshes per 64 ms in Super Mario RPG, Yoshi's Island and a plain cart; longest DDRAM wait
   with an MSU-1 title that streams data (Super Road Blaster) while the OSD is up; `msu_data_base` as the host sent
   it; step 3's CRCs.
9. **MSU-1** [T16b]. An audio-only MSU-1 patch (a long track across a sector boundary, seek, loop) and a
   data-streaming one; each over the ring and forced to SPI. **Acceptance for data: the title streams for 30 minutes
   with `fb0`/fbcon active and no data corruption, and the console text is intact afterwards (H5).** **PAL** [T19]. A
   PAL cart in the PAL image (field rate 50.00 Hz, pitch) and in the NTSC image (runs 0.92 % fast, otherwise
   identical); an NTSC cart in the PAL image.
10. **Soak** [T16b]. Thirty core reloads with the scaler running; one hour of an SA-1 title; one hour of a GSU title;
    board warm.

## Appendix A. Where this document corrects the recon

- The controller's run-time tRCD is 2 clocks. One recon report read `RASCAS_DELAY = 1` (`S/rtl/sdram.sv:60`) as a
  1-clock tRCD; that constant paces only init.
- DLH's ROM address is not settled a `clk_sys` before its strobe: address and strobe are registered on the same edge
  (`S/rtl/chip/DSP/DSP_LHRomMap.vhd:369-381`). It is still a short register-to-pin path.
- GSU CACHE's port A never writes (`S/rtl/chip/GSU/GSU.vhd:622-624`), so it needs two simple copies, not a two-clock
  true dual-port.
- A 5 x MCLK controller clock is reachable at +0.13 ppm (`pll-search.py`, section 2.4, S-C); the recon left it
  unchecked.
- A registered request shifts ROM data from after M6 to after M7, which no `clk_sys` consumer can see (2.4). The cost
  of that option is timing budget, not cycle accuracy.

Revision 2 corrects revision 1 of this document:

- The ch0 return path is one `clk_mem` for a consumer that latches at M8, not two: `dout0`'s sources change at M7
  (2.4). S-B is therefore no worse than S-A on the return.
- The controller's frame is 8 clocks, and the DE10 already issues ch1 commands at M6 and M8 (2.2). A tRRD remedy does
  not need S-C.
- "Proven at 180-225 degrees" overstated the board evidence (2.2), and the read window has two silicon edges, neither
  located (2.2, 2.5).
- The MSU base is the host's word, and `fb0` sits on the DE10's base on this board (2.6).

## Appendix B. More SDRAM areas (owner question; INFERRED)

SNES gains nothing from more SDRAM areas: it uses 32 MB of chip 0, and its ch0/ch1 pairing is already inside one chip's
four banks. The board's second chip shares every pin but the select, so it adds capacity, not a second bus. Three
independent areas exist today as SDRAM, DDRAM (shared with the scaler) and DDRAM2 (fabric LPDDR4B, opt-in). Add-on SDRAM
boards would be new pins and a framework port; a core that pairs two or three SDRAM buses for concurrency (Saturn's
split of work RAM, video RAM and CD buffers is the usual candidate) would need that work first.

## Appendix C. Owner decisions this plan assumes

1. PAL as a second image at -75.56 ppm (3.3), not the cascade's +1.74 ppm, and not a clock mux.
2. 3ac236a now; the other four upstream commits before the first tag (section 1).
3. `MISTER_LW_EVT` not built (4.2).
4. `CLK_VIDEO` at 0 ps and used as the CX4 data RAM's 2x clock (3.2, 5.3).
5. Defaulted ports added to three DE10 VHDL units for the CX4 data RAM (5.3): the only DE10 text change outside guards.
6. Seven to eleven tester builds before fit 1 (2.5), each needing approval; core RTL work proceeds meanwhile.
7. MSU-1 data on this board: the host sends base `0x2200_0000` (H5 a), or `fb0` moves (H5 b). Not an RTL matter.
8. Testing the SPI fallbacks: a per-tier host switch (H8), or approval for one SPI-reference build.
9. If tRRD needs it, a DE25-only pin-schedule difference for paired ch1 accesses (2.5), invisible at `clk_sys`.
10. The release carries two images from two branches; their menu names (T21).

## Appendix D. Review log

Revision 2, review round 1. Each issue was checked against the cited files before it was accepted.

| # | issue | outcome | reason |
|---|---|---|---|
| 1 | 2.2/2.5: read access time never checked | accepted in part | tAC/tOH row, sweep past 247.5 degrees, edge-based pass rule, warm soak and the CL3 note are in. The arithmetic is rejected: it counts CL2 data from READ edge + 2T + tAC, but the part drives from edge + (CL-1)T + tAC (`B/nesctl-tester/sdr_model.sv:128-138`, `SIM.md:12`), so a datasheet window exists, the exposed edge at 135-225 degrees is read hold (the lower one), and CL3 widens only the setup side |
| 2 | 2.4/5.4: `dout0`'s sources change at M7 | accepted | verified at `S/rtl/sdram.sv:427-441` and SA-1's M8 latch. Fix (a) is fit 1's rule. Fix (b) as written is rejected: a register behind the I/O input register cannot load before M7; S-A2 replaces it |
| 3 | 2.4 S-A': output 0 is also `DDRAM_CLK` and the download block | accepted | verified at `S/SNES.sv:1372`, `:733-738`, `S/rtl/ddram.sv:84-135`; form (b) with (a)'s exceptions on what remains; S-A' re-ranked below S-B; T14a lists the crossings |
| 4 | 2.5/R2: tRRD remedy does not need S-C | accepted | verified `st_num` 1-8 (`:177`) and the M6/M8 write (`:270-313`); two request-spacing conditions added for T14a |
| 5 | tRAS and auto-precharge | accepted | row, T03 citation, model switch (`sdr_model.sv:164` builds lockout in) |
| 6 | PAL phase not a whole step | accepted | 6818 ps = 130 steps verified; the cascade line is 6798 ps for 125 steps (the review's 6799 is not reproduced: 125 x 54.386 ps); scaling text replaced |
| 7 | evidence wording | accepted | per `B/nesctl-sweep-20261207/RESULTS.md`; T06 measures 180 and 225 degrees itself |
| 8 | `fb0` on the MSU window is on the board | accepted | `B/bench-log.md:86` (the review cites :87). Option (b) changed: the base is the host's word (`S/rtl/hps_ext.v:166`), so both options are host-side; T16b accepts it |
| 9 | no host switch to force SPI | accepted | H8, R17, the SPI-reference build in T16 |
| 10 | `de10_same.sh` does not run as written | accepted | fcdd6ff is not an object here; wrapper with `':!sys'`. 143 commits touch `sys/` (the review's 156 is not reproduced) |
| 11 | D3 against the dependency table | accepted | D3 now says "before fit 1 (T15)" |
| 12 | board steps without a task | accepted | step 7's SPI half into T16; T16b for MSU-1 and the soak; T21 depends on it |
| 13 | "the host resends over SPI" stated as fact | accepted | now an INFERRED requirement in H3, with a RUN-drop test |
| 14 | ring acceptance is only "a ROM boots" | accepted | CRC over cart SDRAM in T18's build; ring PROVISIONAL until it passes |
| 15 | framework `ram_a5.*` unexplained, duplicate entities | accepted | 5.3 gives the three reasons; T07/T08 check the qip |
| 16 | PAL assets missing from T21 | accepted | both images, the rebased PAL branch, file names |
| 17 | no build budget after T14 | accepted | T15b, 1-2 builds |
| 18 | `de25/SPEC.md` untracked | accepted | T00 is this commit; T01's acceptance widened |
| 19 | T12 cites the wrong bench | accepted | `tb/fio_tb.sv` with its three macros at 23280 ps |
