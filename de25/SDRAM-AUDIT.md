# SDRAM crossing audit (T14a)

Tree: T01's, commit ef6cd9e (DE10 text, including 3ac236a's download refresh). Every `file:line` below is in that
tree; SPEC.md's `S/` numbers are the base's and differ in `SNES.sv` (for example `DDRAM_CLK` is `SNES.sv:1398` here,
`:1372` there). Clocks: `clk_mem` 85.909 MHz (T = 11.64 ns), `clk_sys` = `clk_mem`/4, rising edges aligned. M0 is the
`clk_sys` edge on which a request rises, Mn the n-th `clk_mem` edge after it, so `clk_sys` edges are M4, M8, M12...

Bench: `tb/de25/snes_xing.sh` (about 1 minute). It runs the real S-CPU (`rtl/CPU.vhd`, `rtl/65C816/`), `SWRAM`, and
the SA-1, GSU and DSP_LHRomMap (DLH) mappers, wired as `rtl/SNES.vhd`, `rtl/main.v` and `SNES.sv:727-814` wire them,
to `tb/de25/xing/sdram_vis.vhd` and a pin-level CL2 chip model. `sdram_vis` is a line-for-line VHDL port of
`rtl/sdram.sv`; the script first proves the port against `rtl/sdram.sv` under Verilator on 200 000 random
`clk_sys` cycles: **identical pins, `dout`, `data_read`, `out_*` and `word[]` over 791 986 `clk_mem` cycles.** Generics
`EXTRA0`/`EXTRA1` delay `dout0`/`dout1` by whole `clk_mem` cycles: a consumer that latches at Mk reads stale data
once the delay passes k - 7 (ch0) or k - 8 (ch1). A latch is "stale" when the value it takes differs from the
memory image at the requested address. Programs (`xing/mkrom.py`, hand-assembled, random data): S-CPU ROM loop with
long/indexed reads, WRAM read and write, a ROM-to-`$2180` DMA; SA-1 ROM reads in banks `$00`/`$C2` with I-RAM writes;
GSU cache-fill and ROM-fetch loops with `GETB` (ROM buffer), with the S-CPU parked in WRAM. 2 ms per run.

## 1. First latch edge per consumer (clk_sys rising edges only)

All latches are on rising `clk_sys` edges; no `ROM_Q`/`WRAM_Q` consumer is a falling-edge register (falling-edge
processes exist only in `CEGen.vhd:25`, `GSU.vhd` (not on ROM data; bench: no stale read), `SPC7110_DEC.vhd:177`
(decoder internals)). "Latency" is from the request edge M0.

| consumer | latch | normal | CPU Turbo | SuperFX Turbo | evidence |
|---|---|---|---|---|---|
| S-CPU P65 data, MDR, HDMA fetch (`CPU.vhd:312-332` F edge; cycle table `:244-262`) on SA-1 FastROM | F edge; request at R+1 because SA-1 registers the address at R (`SA1.vhd:272-298`) | **M8** (SlowROM M16) | not allowed (`main.v:1039`) | - | bench SA-1: `8:5503 16:248`; `EXTRA0=2`: 3600 stale |
| S-CPU on DLH, GSU, CX4, SPC7110, BS-X, Sufami ROM (address and `ROM_RD` registered on `SYSCLKR_CE`) | F edge | M12 FastROM, M20 SlowROM | **M8** (Turbo ROM MID 1/LAST 3) | - | bench DLH: normal `12:3972`, Turbo `8:6251`; `EXTRA0=2` Turbo: 151 stale, normal 0. GSU (`GSU.vhd:1243-1258`), CX4, SPC7110 (`SPC7110Map.vhd:141-147,160-168`), BS-X (`BSXMap.vhd:202-221`), Sufami (`SufamiMap.vhd:95-111`): same register pattern, by reading |
| S-CPU on S-DD1 ROM | F edge | M12 / M20 | not allowed (`main.v:1039`) | - | reading (`SDD1.vhd:313-316,376`) |
| S-CPU WRAM (`dout1`, `SNES.sv:814`) | F edge | M20 | M16 (Turbo RAM MID 1/LAST 5) | - | bench: `20:212` (SA-1), Turbo DLH `16:311`; `EXTRA1=4`: trace identical |
| DMA, A-bus or `$2180` (`CPU.vhd:272-288,307-325`, MID 3/LAST 7) | F edge | M16 | M16 | - | reading; bench DMA in every S-CPU program, no stale |
| SA-1 P65 data, MDR, VBP, DMA (`SA1.vhd:272-300,397-404,537,1021,1108-1118`) | `EN = SA1_EN and CLK_CE` | **M8** | - | - | bench: `8:10214 16:2670 24:29`; `EXTRA0=1` trace identical, `EXTRA0=2`: 3672 stale. **This is the acceptance waveform** |
| GSU ROMDR, ROM buffer, cache fill (`GSU.vhd:1114-1210`, request `:1238-1262`) | `ROM_ACCESS_CNT = 0` on EN | M16 (CLS 0), M12 (CLS 1) | - | **M8** (14 of 10 404 latches in 2 ms; the rest M12+) | bench CLS 0/1 x Turbo 0/1; `EXTRA0=2` without Turbo: trace identical; with Turbo: 14 stale and the GSU program diverges |
| CX4 cache fill, DMA, MBR (`CX4.vhd:586-600,641-644,1017-1036,1511`; request `:526-541`) | `CACHE_WAIT_CNT = WS1` on EN (CE about 93 % of `clk_sys`, `CX4Map.vhd:79-85`) | M12 with the reset `WS1 = 3` (`:218`); **M8 or earlier if software writes `WS1` < 2** (`:265`) | - | - | reading only; settled for the DMA by `xing/cx4_tb.vhd` (section 5) |
| S-DD1 decoder input (`InputMgr.vhd:69-80`) | `WAIT_ACCESS = 1` after the last `ROM_RD` | M12 | - | - | reading |
| SPC7110 data ROM (`SPC7110Map.vhd:133-157`, `SPC7110.vhd:500-546`) | `DROM_RDY` two `clk_sys` after `ROM_RD` | M12 | - | - | reading |
| DSPn, OBC1 (in DLH) | no `ROM_Q` consumer (own BRAM, BSRAM) | - | - | - | reading `DSP_LHRomMap.vhd` |
| BS-X PSRAM/datapak (S-CPU path only); writes on ch0 at F+1 (`BSXMap.vhd:192-242`) | S-CPU F edge | M12 / M20 | M8 | - | reading |
| Sufami Turbo | S-CPU F edge | M12 / M20 | M8 | - | reading |
| savestate handler | `rom_q` is an input never read (`savestates.sv:19`); data goes through `ddram` | - | - | - | reading |
| MSU | `ddram` only (`SNES.sv:1400-1446`) | - | - | - | reading |
| DLH `OPENBUS <= DI` on `SYSCLKR_CE` (`DSP_LHRomMap.vhd:369-381`) | R edge, previous word | M0 of the next cycle (>= M12) | >= M8 | - | reading |

So **two Turbo options create M8 consumers the normal speed does not have**: CPU Turbo on every mapper that allows it
(normal minimum M12), and SuperFX Turbo on the GSU (normal minimum M12). The SA-1 has M8 consumers at normal speed,
both its own CPU and the S-CPU on SA-1 FastROM. 2.4's rule applies: if only a Turbo path fails timing, the option is
hidden before the split is changed; the SA-1 paths cannot be hidden.

**ch1 (`dout1`) has no consumer before M16** (S-CPU Turbo RAM; DMA M16; normal M20). `EXTRA1=4` leaves every trace
identical. The `dout_buf[1]` multicycle (spec 5.4, `-start -setup 2`, use at M12) is safe.

### M8-consumer list for T13

1. S-CPU P65 data input, MDR and HDMA/DMA data registers (`CPU.vhd`), from `ROM_Q`: SA-1 FastROM at normal speed;
   any CPU-Turbo-allowed mapper with Turbo on.
2. SA-1: P65 data input, MDR, VBP and DMA registers (`SA1.vhd:397-404,1021,1108-1118`).
3. GSU: ROMDR, ROM buffer, cache write data (`GSU.vhd:1114-1210`), with SuperFX Turbo only.
4. CX4: cache, DMA and MBR (`CX4.vhd:586-644,1036,1511`): since c2b4bae the ROM DMA to its data RAM latches at M8 at the
   reset `WS1` of 3 (section 5).
5. Through the core's combinational paths: anything these registers feed is not an endpoint, but `ROM_Q` also
   reaches `WRAM_D`/`din1` (DMA ROM to `$2180`) and BSRAM write data; both are written on F edges >= M12.

No consumer of `ROM_Q` or `WRAM_Q` other than these latches before M12; per-consumer multicycles are possible only for
items not in this list and only together with all their sources (the S-CPU, which shares `DI`, is in it).

## 2. Request spacing per mapper (bench, `clk_mem` cycles, minimum and its count per 2 ms)

Columns after ch1 count `rd1` and `wr1`; "rd0 after rd1" counts reads only. Paired: `rd0` and a ch1 strobe on one edge.

| mapper / option | rd0 -> rd0 | new-word rd0 -> new-word rd0 | ch1 -> ch1 | paired -> next ch0 | paired -> next ch1 | ch0 after ch1 | rd0 after rd1 | paired edges | rd0 on falling edge |
|---|---|---|---|---|---|---|---|---|---|
| SA-1 | 8 (21 476) | 8 | 32 | 8 (1) | 32 | **4 (590)** | **4 (211)** | 1 | 0 |
| DLH | 12 | 24 | 32 | 20 (212) | 32 | 4 (379) | 20 (212) | 212 | 0 |
| DLH, CPU Turbo | 8 | 16 | 24 | 16 (311) | 24 (26) | 4 (597) | 16 (311) | 311 | 0 |
| GSU, CLS 0/1, SuperFX Turbo 0/1 | 8 | 8 | 32 | 20 (27) | 32 | 4 | **4 (3 744)** | 27 | 0 |

By reading, for the mappers not run: every `rd0` source is a one-`clk_sys` pulse from a rising-edge register (DLH,
S-DD1 `SDD1.vhd:376`, SPC7110 `SPC7110Map.vhd:160-168`, BS-X `BSXMap.vhd:217`, Sufami `:100-105`, CX4 `CX4.vhd:526-541`, GSU
`:1238-1262`; SA-1 `ROM_RD_N <= CLK_CE`, `SA1.vhd:537`), so two `rd0` rises are at least 2 `clk_sys` (8 `clk_mem`)
apart. `rd1` is `READ_PULSE` (`SNES.sv:765-767`, R edge) and `wr1` is `SNES_SYSCLKF_CE` (`:801`), once per CPU cycle;
the WRAM clear writes every 2 `clk_sys` (`SNES.sv:664-681`) with `rd0` held at 0. Download: `rd0 = dl_refresh`, one
pulse per `ioctl_wr` or per 64 idle clocks (`SNES.sv:733-754`). Reset: `RESET_REFRESH` every 4 `clk_sys` (`:614-619`).

**No request rises on a falling `clk_sys` edge** (bench count 0 in every run; by reading, every strobe is a rising-edge
register or a function of them).

**A ch0 read rises one `clk_sys` after an unpaired ch1 read** with the SA-1 (211 per 2 ms) and the GSU (3 744 per
2 ms; its `rd0` pulses every 2 `clk_sys` while it owns the ROM, `GSU.vhd:1250-1254`), never with DLH (minimum 16).
The SA-1 never pulses `rd0` at the S-CPU's R edge, so its S-CPU WRAM reads are unpaired. The DE10 controller then
restarts `st_num` (`sdram.sv:301`) inside ch1's frame; the port check and the zero stale WRAM latches show the DE10
schedule handles it, and late ch1 (2.5) does not touch unpaired reads.

### Questions T04 left for T14a (WAVE1-NOTES, T04)

- **Falling-edge `ROM_Q` consumer at M2 (S-B):** none. Every consumer in section 1 latches on a rising `clk_sys` edge.
- **ch0 write paired with a ch1 access (wr0+wr1, wr0+rd1):** unreachable. Bench count 0 in every run. By reading,
  the only ch0 writes are the download (`SNES.sv:756-763`, CPU in reset, so no WRAM access) and BS-X PSRAM/datapak
  (`BSXMap.vhd:217-242`): `wr0` rises one `clk_sys` after the F edge's `SYSCLKF_CE`. `wr1` is combinational with
  `SYSCLKF_CE` (`SNES.sv:801`), so it rises one `clk_sys` earlier, and `rd1` rises at R. The WRAM clear (`wr1` every
  2 `clk_sys`) holds `rd0` at 0 and runs with no mapper write.
- **S-A2's condition (no request on the `clk_sys` edge after any ch1 read):** **fails** with the SA-1 and the GSU
  (counts above). S-A2 as T04 built it is not usable on those mappers.

Chip model (`xing/sdr_chip.vhd`, all runs): no command error (tRCD, closed bank, REFRESH with an open bank, tRFC).
ACTIVEs one clock apart (tRRD 11.64 ns, SPEC 2.2): SA-1 0, DLH 192, DLH Turbo 286, GSU 6 per 2 ms: they are the
paired reads.

### Late-ch1's two conditions (2.5)

- (a) **Yes, it holds.** No ch0 request rises on the `clk_sys` edge after a paired one: minimum 16 `clk_mem` (4
  `clk_sys`, DLH with Turbo), and by construction at least 8 (every `rd0` is a one-`clk_sys` pulse).
- (b) **Yes, it holds.** No ch1 request follows a paired one within 2 `clk_sys`: minimum 24 `clk_mem` (6 `clk_sys`,
  Turbo RAM). By reading, a paired request is a WRAM read at R; that cycle has no `wr1`, and the next R is at least
  6 `clk_sys` later (Turbo RAM MID 1/LAST 5); DMA cycles are 8 `clk_sys`.

## 3. Register transfers between clk_sys and clk_mem (2.4, S-A')

Bit counts are register bits whose D or enable cone contains a signal of the other domain.

| direction | endpoint registers (`file:line`) | bits | source |
|---|---|---|---|
| sys -> mem | `sdram.sv:202-204` `old_rd0/rd1/wr0/wr1`, `old_sni_rd/wr` | 6 | `rd0`, `rd1`, `wr0`, `wr1`, SNI strobes |
| sys -> mem | `sdram.sv:206-219` `sni_rd_pending_`, `sni_wr_pending_` | 2 | SNI (`sni.sv`, `clk_sys`, `SNES.sv:1023`) |
| sys -> mem | `sdram.sv:223-310` `addr[0..1]` 48, `din[0..1]` 32, `word[0..1]` 2, `read`/`write`/`is_sni` 6, `rfs` 1, `sni_ready` 1, `st_num` 4 | 94 | `addr0/1`, `din0/1`, `word0`, strobes, `rfs1`, `raw_req_test` (`:136`, `addr0` against `addr[0]`) |
| sys -> mem | `sdram.sv:398` `state[1]` (CMD 2, ADDR 23, BANK 2, RD, WE, BE 2, DATA 16, RFS, SNI), via `state[0]` (`:322-394`), whose branch select is `rd0 && !old_rd0` / `wr0` / SNI | 49 | `rd0`, `wr0`, `addr0`, `sni_addr` |
| sys -> mem | `sdram.sv:458-490` pin registers `nRAS/nCAS/nWE` 3, `BA` 2, `A` 13, `DQ` 16 + output enable | 35 | as `state[1]`; the 1-`clk_mem` request path of 2.4 |
| sys -> mem | `SNES.sv:756-763` `sdram_download_addr` 24, `_data` 16, `_wr` 1, `_en` 1 | 42 | `ioctl_wr`, `addr_download`, `ioctl_dout`, `dl_wr`, `sdram_download` |
| sys -> mem | `ddram.sv:84-200` (`DDRAM_CLK = clk_mem`, `SNES.sv:1398`): `ram_address` 29, `ram_data` 64, `ram_be` 8, `ram_read`, `ram_write`, `ram_burst` 8, `ch`, `state` 2, `cache_addr` 29, `cache_addr2` 29, `cache_valid` 2, `rom_ack`, `rd_ack2`, `ram_q` 64, `ram_q2` 64 | 304 | `rom_req` toggle with `rdaddr`, `rom_din`, `rom_be`, `rom_we` (savestates, `main.v:596-602`); `rd_req2` toggle with `rdaddr2` (`msu_data_store`, `SNES.sv:1400-1416`); `cache_rst = ~RESET_N` |
| mem -> sys | `dout0` = `ROM_Q` 16: `rbuf`, `dout_buf[0]`, `data_read0_new`, `word[0]` (`sdram.sv:426-440`) | 16 out | every mapper `rom_q` (`main.v:384-883`), mux `:1041-1211`; consumers in section 1 |
| mem -> sys | `dout1` 16 (`WRAM_Q` = bits 7:0, `SNES.sv:814`): `dout_buf[1]`, `word[1]` (`:441`) | 16 out | SWRAM/S-CPU, DMA, mapper `DI` (BSRAM write data) |
| mem -> sys | `sni_dout`, `sni_ready` (`sdram.sv:113`, `:175-199`) | 17 out | `sni.sv` (static on DE25: no UART, SPEC D10, 2.3) |
| mem -> sys | `ddram` `rom_ack`, `ram_q` -> savestates `SS_DDR_ACK/DI` (`main.v:596-597`); `rd_ack2`, `ram_q2` -> `msu_data_store` | 130 out | toggle handshake, no synchroniser (synchronous clocks) |
| mem -> mem through the core | `dout0` -> `DI` -> `WRAM_D` -> `din1` -> `din[1]` (DMA ROM to `$2180`); `dout0` -> BSRAM `data_a` | - | written at F edges >= M12; a clk_mem-to-clk_mem path of >= 5 clocks |

Totals: `clk_sys` to `clk_mem` endpoints: `sdram` 186 bits (of which SNI-only 2 + parts of others), download 42,
`ddram` 304; **532**. `clk_mem` to `clk_sys` sources: 179 bits.

### The crossing list S-A' needs

- S-A' item 1 (`DDRAM_CLK = clk_sys` under `MISTER_DE25`) removes the 304 `ddram` endpoints and the 130 return bits.
- What item 2's multicycle then covers: `sdram`'s 186 endpoints (6 + 2 + 94 + 49 + 35) and the 42 download
  registers: **228 bit endpoints**, every one with a hold requirement longer than d.
- What d costs on the return: every consumer in the M8 list above (S-CPU on SA-1 FastROM and with CPU Turbo; SA-1;
  GSU with SuperFX Turbo; CX4 until settled) has 11.64 - d ns from `dout_buf[0]`/`data_read0_new`/`rbuf`.
- SNI's 2 + 17 bits stay in the analysis though static on DE25; T13 may cut them only with a false path that names them.

## 4. What reading leaves open

- CX4 with a low `WS1`: the ROM DMA is settled in section 5; the cache fill and MBR at `WS1` < 2 are still by reading.
- S-DD1, SPC7110, BS-X, Sufami, CX4 were not simulated; their rows are by reading.
- The GSU's M8 latches under SuperFX Turbo are 14 per 2 ms in this program; which `ROMST` path takes them was not
  isolated.

## 5. The CX4's ROM DMA after upstream c2b4bae (2026-12-24)

`snes_xing.sh` now runs `CX4Map` on the controller port (`xing/cx4_tb.vhd`): 30 DMAs of 192 bytes from ROM to the CX4's RAM
for each `WS1`, at 30 start phases, then the RAM is compared with the ROM. c2b4bae ends each read one CX4 clock sooner.

| | before (1192964) | merged |
|---|---|---|
| `clk_sys` a byte at `WS1` 3 (the reset value) | 5.37 | 4.30 |
| lowest `WS1` with no wrong byte | 2 | 3 |
| the same with `dout0` one `clk_mem` late (M8 still met) | 2 | 3 |
| the same with `dout0` two `clk_mem` late (M8 missed) | 3 | 4 |

- So at `WS1` 3 the DMA is an M8 consumer now, where it was M12. `SNES_DE25.sdc` needs no change: it keeps one `clk_mem`
  from `dout_buf[0]` and `data_read0_new` to every consumer, and at M8 the `rbuf` bypass is off.
- At `WS1` 2 the DMA now reads early (2,439 of 5,760 bytes wrong) where it did not before. That is upstream's text on the
  controller's own timing, the same on the DE10. No game's `WS1` was looked up here.
- The `$7000-$7BFF` and `$7FC0-$7FEF` mirrors (cd7fd14): 0 wrong reads.
