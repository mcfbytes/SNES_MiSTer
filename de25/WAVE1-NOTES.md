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
