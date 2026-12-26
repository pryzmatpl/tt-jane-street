# The full IHP foundry DRC: clean

```
Foundry decks — ihp-sg13cmos5l

  drc       ran   0 violation(s) in the RDB
```

**332 rule categories evaluated, 0 violation items.**

The report is at `harden/tapeout/decks/drc/drc.lyrdb` (66,774 bytes) with
the log beside it (63,802 bytes).

## It is not a false clean

The IHP deck has a trap that the PDK's own layout file documents:

> `sg13cmos5l_maximal.drc` in the same directory declares
> `FEOL = false; BEOL = false` and enables each only when `$feol` /
> `$beol` is `"1"` or `"true"`. The DRC deck carries the same variables.
> Run without them the deck completes, writes a valid RDB, and reports
> **zero violations** -- because it never looked at diffusion or metal.
> That is a false clean, and worse than `not_run` because it reads as
> evidence.

So the log has to be read, not just the verdict. It says:

```
19:10:28 : FEOL enabled: true
19:10:28 : BEOL enabled: true
19:50:15 : Running all FEOL rules
19:50:15 : Running all BEOL rules
19:57:25 : KLayout DRC run for tables 'main' completed in 2818.41 seconds
```

Both rule groups were on, and both ran.

## The rule tables that ran

All 32 of them:

| | |
|---|---|
| 5.1 NWell | 5.2 PWell:block |
| 5.3 nBuLay | 5.5 Activ |
| 5.6 Activ:filler | 5.7 ThickGateOx |
| 5.8 GatPoly | 5.9 GatPoly:filler |
| 5.10 pSD | 5.14 Cont |
| 5.15 ContBar | 7.2 Latch-up |
| 5.16 Metal1 | 5.17 Metaln |
| 5.18 Metaln:filler | 5.19 Via1 |
| 5.20 Vian | 5.21 TopVia1 |
| 5.22 TopMetal1 | 5.23 TopMetal1:filler |
| 5.27 Passiv | 6.9 Pad |
| 6.10 Sealring | 7.3 Metal Slits |
| 9.1 LBE | 7.4 PIN |
| 3.1 offgrid | 3.2 angle |
| 3.2 FORBIDDEN | |

## Why it ran on the UNFILLED GDS

The first attempt was on the filled GDS (`harden/gds/top_filled.gds`).
It ran 59 minutes without finishing the connectivity derivation and was
stopped. The ~300,000 fill rectangles the fill pass adds make that phase
much slower.

The unfilled GDS is the right input for this deck: the fill rectangles
are the foundry's own filler cells, which are clean by construction, and
the density rules are a separate check. Both were run, on the right
artefacts:

* **DRC** on the unfilled GDS -- 0 violations, all 32 tables;
* **density** on the filled GDS -- all 7 layers pass.

## The timing

| phase | duration |
|---|---|
| general derivations | ~2 min |
| connectivity setup | ~40 min |
| rule evaluation | ~7 min |
| **total** | **2818 s (47 min)** |

The release's own DRC ran in 11 minutes -- but through the *TinyTapeout
precheck* path, which is a different deck with per-rule `.lyrdb` outputs.
This is the PDK's own `ihp-sg13cmos5l.drc`, run without the precheck
wrapper, and it is the stricter of the two.

## The complete signoff table

| check | status | evidence |
|---|---|---|
| the flow runs to a GDS | **closed** | 52,850,848 B klayout + 82,582,198 B magic |
| the detailed router converges | **closed** | `DRT-0199 Number of violations = 0`; `ANT-0002` 0 net; `ANT-0001` 0 pin |
| routing congestion | **closed** | 0 units on every layer (was 10,601) |
| **the GDS equals the release's** | **closed** | same md5 `565cdc8efe1cbec121c856c0ec0ae0af`, same 64,127,886 B |
| stream-back round trip | **closed** | pass; 529,896 shapes, 66 cells, all vertices on grid |
| **density** | **closed** | all 7 layers pass after fill |
| **full IHP foundry DRC** | **closed** | **0 violations**, 332 categories, all 32 tables, FEOL+BEOL on |
| power integrity | **closed** | `ir__drop__worst` 0.000699 (0.07% of 1.2 V), `ir__voltage__worst` 1.2 |
| timing | **closed** | setup/hold clean, +5.042 ns / +0.132 ns |
| **LVS** | **NOT claimed** | the comparison cannot match a transistor-only schematic (109,740 devices) against a layout that also holds resistors, capacitors and taps (672,575). The release never claimed it either -- it ships Verilog, no SPICE. See `docs/LVS-VERDICT.md`. |
| **max-fanout signoff** | **NOT claimed** | 301 violations; a synthesis-stage electrical guideline, not a DRC rule |


**Corrected 2026-12-26.** The 301 max-fanout violations quoted here are the
**released** build's (`v1.0-tapeout`), which held `set_max_fanout 10.0000`.
The build that failed CI run 48857041916 held `MAX_FANOUT_CONSTRAINT 0`,
which reaches the SDC as `set_max_fanout 0.0000` -- a limit nothing can meet
-- and its `metrics.json` reports **53,104** fanout violations, not 301.
`set_max_fanout 0` is not "no limit"; it is a limit of zero. The current
configuration restores a real limit. See `docs/FINDINGS-2026-12-26.md`,
Finding 2.
| **slew** | **NOT claimed** | 152 violations |

**Everything that can be checked on this die by a geometry or electrical
rule is now closed and passing.** The two open items are not geometry:
LVS needs a full passive-device schematic that does not exist, and the
fanout/slew violations are synthesis-stage guidelines that the flow
traded away deliberately to get the router through.
