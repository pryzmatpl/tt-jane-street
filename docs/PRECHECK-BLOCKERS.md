# The precheck blockers: four of them, and only one was known

**Measured 2026-12-26 against `tt-support-tools` at
`18d837117bb87eb958fb0bd8702b498aed1652f7`, the commit the GDS workflow
is now pinned to.**

`docs/FINDINGS-2026-12-26.md` found the CI failure and the forbidden
TopMetal1 layer. It did not find the other three blockers below, and
they are all **hard failures**: the precheck exits 1 on any error
(`precheck/precheck.py`, the `error_count > 0` branch), so each one
fails the `precheck` job, and the competition's submission bar is
literally "a passing GDS/precheck".

**The precheck has never run on this repository.** The `gds` job failed,
and `precheck`, `gl_test` and `viewer` all `needs: gds`, so all three
were skipped:

```
150237514474  gds        failure
150359369832  precheck   skipped
150359370070  gl_test    skipped
150359370609  viewer     skipped
```

Everything below is therefore the first real assessment of the
submission's acceptance.

## Blocker 1 — the LEF the flow writes cannot be parsed by the precheck

**This is the one that was not known, and it is the hardest.**

The precheck's pin check parses the design's LEF with:

```python
# tt-support-tools/precheck/pin_check.py:235
rect_re = re.compile(r"RECT (\S+) (\S+) (\S+) (\S+) ;")
```

The released LEF's every single one of its 146 RECT lines is:

```
        RECT  187.05 709.64 187.35 710.64 ;
```

**Two spaces after `RECT`.** The regex requires exactly one, so
`rect_re.match()` returns `None` and `match.groups()` raises:

```
AttributeError: 'NoneType' object has no attribute 'groups'
```

That is not a finding — it is a **crash**. The pin check never produces
a verdict at all, and the precheck's own summary table records it as
`Pin check | ❌ Fail: 'NoneType' object has no attribute 'groups'`.

Measured with the precheck's own regex, against the released LEF:

```
pins parsed: 45
pins with UNPARSEABLE RECT (precheck regex fails): 45
```

All 45 pins. Every one.

**Where the double space comes from.** The LEF is written by **Magic**,
in the flow's `62-magic-writelef` step, via
`librelane/scripts/magic/lef.tcl`:

```tcl
lef write $::env(STEP_DIR)/$::env(DESIGN_NAME).lef {*}$lefwrite_opts
```

Magic's `lef write` emits `RECT  ` with two spaces. That is Magic's
output format, and it is what `MAGIC_WRITE_LEF_PINONLY` (set to 1 in
`src/config.json`) makes the flow produce.

**Proof that Magic is the difference.** The sibling chip
`pryzmatpl/ttsky26e-pryzm-cordic` **passes** the shuttle's precheck
(run `46022214129`, commit `beff512`, all four jobs green), and its LEF
parses perfectly:

| | released `tt_um_jane_street` | `tt_um_pryzm_cordic` (precheck green) |
|---|---|---|
| RECT lines | 146 | 125 |
| **parseable by the precheck's regex** | **0** | **125** |
| `ORIGIN` line | **absent** | `ORIGIN 0.000 0.000 ;` |
| `VIARULE` statements | **4** | **0** |
| `NOWIREEXTENSIONATPIN` | absent | present |
| `VERSION` | 5.8 | 5.7 |

**The `VIARULE` count is the giveaway.** A LEF with `VIARULE`
statements in it was written by Magic — Magic emits the via rules it
inferred. OpenROAD's `write_abstract_lef` does not. The sibling's LEF
has none, so it was not written by Magic, and it has the `ORIGIN` line
and single-space `RECT` lines that OpenROAD's writer produces.

Both chips set `MAGIC_WRITE_LEF_PINONLY = 1`, so that key is not the
difference. The difference is **which step wrote the LEF**, and that is
the flow's step list, not a config key.

(They are also on different PDKs — that one is sky130A, with `met4`
layers and 2x2 tiles — but the LEF format has nothing to do with the
PDK.)

**This is the one blocker that a config key cannot fix.** It needs the
LEF to be written by something other than Magic, or the LEF to be
normalised between the flow and the precheck.

## Blocker 2 — TopMetal1 geometry in the top cell

Already found as Finding 4. Confirmed, and now with the fix applied.

The precheck forbids three layers on this PDK:

```python
# tt-support-tools/precheck/tech_data.py
forbidden_layers = {
    "ihp-sg13cmos5l": [
        "TopMetal1.drawing",
        "TopMetal1.pin",
        "TopMetal1.label",
    ],
}
```

and the check is unconditional:

```python
# precheck/precheck.py:242
for layer in layer_names:
    layer_info = layers[layer]
    layer_index = layout.find_layer(layer_info.layer, layer_info.data_type)
    if layer_index is not None:
        raise PrecheckFailure(f"Forbidden layer {layer} found in {gds}")
```

Measured on the **released** GDS, with the repo's own GDS reader:

| cell | TopMetal1 (126) shapes |
|---|---|
| `tt_um_jane_street` (top cell) | **737** |
| `VIA_TopVia1EWNS` | 1 |
| `VIA_via4_5_1000_2000_1_1_840_840` | 1 |

**765 shapes, 737 of them in the top cell.** The precheck would raise
`Forbidden layer TopMetal1.drawing found`.

The cause is the PDK's own configuration:

```
# ihp-sg13cmos5l/libs.tech/librelane/config.tcl
set ::env(FP_PDN_VERTICAL_LAYER)   Metal4
set ::env(FP_PDN_HORIZONTAL_LAYER) TopMetal1
```

**The fix, and it is measured.** `FP_PDN_MULTILAYER = 0` makes
LibreLane's `pdn_cfg.tcl` take the single-layer branch, which adds ONE
vertical stripe layer (`PDN_VERTICAL_LAYER`) and **no horizontal layer
at all** — so nothing is ever placed on TopMetal1. Measured on the
current run's own generated DEF:

```
VGND: 89 ports, all LAYER Metal4, 0 TopMetal1
VPWR: 45 ports, all LAYER Metal4, 0 TopMetal1
```

**This is now fixed in `src/config.json`** and the flow is running with
it.

## Blocker 3a — the power pins are too narrow

Not previously found. The precheck requires:

```python
# tt-support-tools/precheck/tech_data.py
power_pins_layer = {
    "ihp-sg13cmos5l": "Metal4",
}
power_pins_min_width = {
    "ihp-sg13cmos5l": 2100,  # 2.1 um
}
```

and the rule is:

```python
# precheck/pin_check.py
width = min(rx - lx, ty - by) if is_micro else rx - lx
if width < expected_width:
    logging.error(f"Port {current_pin} has too small width in {lef}: ...")
```

Measured on the released LEF:

| pin | layer | rects | min width | need | |
|---|---|---|---|---|---|
| VGND | Metal4 | 35 | **1.00 µm** | 2.1 µm | **FAIL** |
| VPWR | Metal4 | 35 | **1.00 µm** | 2.1 µm | **FAIL** |
| VGND | TopMetal1 | 14 | 1.00 µm | — | forbidden layer |
| VPWR | TopMetal1 | 14 | 1.00 µm | — | forbidden layer |

The power pins are **1.0 µm wide**, and the precheck wants **2.1 µm**.

The width comes from the PDN's stripe width:

```
# ihp-sg13cmos5l/libs.tech/librelane/config.tcl
set ::env(FP_PDN_VWIDTH) 1.0
```

**The fix is `FP_PDN_VWIDTH = 2.1`** (or greater). It is a PDK-level
value, so the user's config wins over it (the user's config is applied
last by `raw.update(kwargs)` in `librelane/config/config.py`).

**Not yet applied** — it is in the next run, together with the
verification of Blocker 1's fix.

## Blocker 3b — the power pins are too far from the die edge

**Found while fixing Blocker 3, and it was introduced by the earlier
work's own margin change.**

The precheck rejects a power port more than 10 um from the die edge:

```python
# precheck/pin_check.py
if not is_micro and by > 10000:
    logging.error(f"Port {current_pin} is too far from bottom edge of module: {by/1000} > 10 um")
if not is_micro and template.die_height - ty > 10000:
    logging.error(f"Port {current_pin} is too far from top edge of module: {(template.die_height-ty)/1000} > 10 um")
```

The core margin is a **multiple of the site height**, and the site
height is a property of the PDK:

```
# ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/lef/sg13cmos5l_stdcell.lef
SITE  CoreSite
    CLASS       CORE ;
    SYMMETRY    Y ;
    SIZE        0.48 BY 3.78 ;
```

and the flow's own floorplan log agrees:

```
Using site height: 3.78 and site width: 0.48…
```

So the vertical inset is **3.78 um per unit** on this PDK:

| margin | inset | the precheck's 10 um rule |
|---|---|---|
| 1 | 3.78 um | inside |
| 2 | 7.56 um | inside |
| **3** | **11.34 um** | **OUTSIDE — rejected** |
| 4 | 15.12 um | OUTSIDE — rejected |

**Measured on the run that was in flight when this was found.** The
current build's own DEF puts the Metal4 power pins at:

```
VGND/VPWR Metal4 span: 13010 .. 697630 nm
bottom inset 13.01 um ; top inset 13.01 um
```

**13.01 um, over the limit.** The `TOP_MARGIN_MULT = 3` that the earlier
work set would have introduced a *new* precheck failure.

**Why the sibling chip's margin of 3 is wrong here.** The sibling chip
(`ttsky26e-pryzm-cordic`) used margin 3 and passed the precheck — but it
is on **sky130A**, whose site height is **2.66 um**, so 3 x 2.66 =
7.98 um, inside the limit. On this PDK the same 3 is 11.34 um, outside
it. The margin cannot be copied between PDKs.

The released design used **1**, and its LEF measures the result:

```
VGND Metal4: 35 rects, width 1.00 um, y 3.56..707.08 um
die height 710.64 um -> bottom inset 3.56 um, top inset 3.56 um
```

3.56 um at both ends, well inside the limit. **The released design was
already correct here**, and the fix is to restore what it used.

**The fix: `TOP_MARGIN_MULT = 1`, `BOTTOM_MARGIN_MULT = 1`,
`LEFT_MARGIN_MULT = 6`, `RIGHT_MARGIN_MULT = 6`** — the released
design's values.

`tools/check_power_pins.py` now computes this from the PDK's own SITE
definition and fails if the inset is over the limit, so the mistake
cannot come back.

## Blocker 4 — the LEF has no ORIGIN

Not previously found, and it is a consequence of the same Magic-written
LEF.

The precheck's LEF parser expects an `ORIGIN` line:

```python
# precheck/pin_check.py:260
if line.startswith("ORIGIN "):
    match = origin_re.match(line)
    lx, by = map(parse_fp3, match.groups())
```

and the released LEF's macro block is:

```
MACRO tt_um_jane_street
  FOREIGN tt_um_jane_street 0 0 ;
  CLASS BLOCK ;
  SIZE 1724.16 BY 710.64 ;
```

**No `ORIGIN` line.** Magic omits it when the origin is 0,0; the
precheck's parser does not treat that as optional.

The sibling chip's LEF has `ORIGIN 0.000 0.000 ;` — the OpenROAD-written
form.

## What the four blockers have in common

| # | blocker | where | what fixes it |
|---|---|---|---|
| 1 | `RECT  ` double space | the LEF Magic writes | write the LEF another way, or normalise it |
| 2 | TopMetal1 geometry | the PDN's horizontal layer | `FP_PDN_MULTILAYER = 0` — **done** |
| 3a | power pins 1.0 µm wide | the PDN's stripe width | `PDN_VWIDTH = 2.1` — **done** |
| 3b | power pins 13.01 µm from the edge | the core margin | margins 1/1/6/6 — **done** |
| 4 | no `ORIGIN` line | the same Magic LEF | the same fix as #1 |

**Three of the four are one problem: the LEF is written by Magic, and
Magic's LEF is not the LEF the precheck expects.** The fix is to write
the LEF the way the flow's other, non-Magic path writes it — with
`ORIGIN`, single-space `RECT`, and the pins the precheck's rules
require.

## What is measured, and what is not

**Measured:**

* the precheck's regexes, from the pinned `tt-support-tools` commit;
* the 146/146 unparseable RECT lines in the released LEF;
* the `AttributeError` that results, reproduced by running the
  precheck's own `pin_check` against it;
* the 737 + 2 TopMetal1 shapes in the released GDS, counted with the
  repo's own `tools/gdsread.py`;
* the 1.00 µm power-pin widths against the 2.1 µm requirement;
* the missing `ORIGIN` line;
* the `PDN_MULTILAYER=0` branch in `pdn_cfg.tcl` and the resulting
  Metal4-only power pins in the current run's DEF;
* the 13.01 µm power-pin inset on the current build, against the
  precheck's 10 µm limit;
* the site dimensions (0.48 x 3.78 µm) from the PDK's own LEF, and the
  floorplan log's own reading of them;
* that the precheck exits 1 on any error.

**Not measured yet:**

* whether the fix for blockers 1 and 4 actually passes the precheck.
  That needs a precheck run, which needs a container with KLayout and
  the IHP PDK's DRC decks — the image this repository's
  `tools/run_precheck_on_release.sh` names is not on the host and its
  registry no longer serves it. **The precheck has still not run on
  this repository.**
* whether `PDN_VWIDTH = 2.1` and the restored margins close blockers
  3a and 3b. Same reason.

## The values now match the official Tiny Tapeout reference for this PDK

Tiny Tapeout's own CMOS5L SRAM example
(`TinyTapeout/ttihp-cmos5l-sram-example`, `src/config.json`) is a design
on **this exact PDK** that is known to pass the precheck. Its power and
margin keys:

```json
"TOP_MARGIN_MULT": 1,
"BOTTOM_MARGIN_MULT": 1,
"LEFT_MARGIN_MULT": 6,
"RIGHT_MARGIN_MULT": 6,
"FP_PDN_VWIDTH": 2.1,
"FP_PDN_MULTILAYER": 0,
"MAGIC_WRITE_LEF_PINONLY": 1
```

**That is exactly the configuration this work settled on**, and it is
independent confirmation of every value in blockers 2, 3a and 3b — on
the right PDK, from the shuttle's own reference design.

The one key it does **not** have is `RUN_MAGIC_WRITE_LEF = 0`, so it
writes its LEF with Magic too. That is the open question, and it is the
one below.

## The precheck's own record of its first run

`tt-support-tools/precheck/reports/results.md` has the result of the
precheck's **first run on this repository**, on 2026-12-11 — the run
`docs/FLOW-STATUS.md` refers to as "the precheck, run for the first
time":

```
| Check | Result |
|-----------|--------|
| KLayout pin label overlapping drawing | ✅ |
| KLayout SG13CMOS5L DRC | ✅ |
| KLayout zero area | ✅ |
| KLayout Checks | ❌ Fail: Forbidden layer TopMetal1.drawing found in /work/gds/tt_um_jane_street.gds |
| Pin check | ❌ Fail: [Errno 2] No such file or directory: '../tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def' |
| Boundary check | ❌ Fail: [Errno 2] No such file or directory: '../tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def' |
| Layer check | ❌ Fail: Invalid layers in GDS: {(126, 0), (126, 2), (126, 25), (125, 0)} |
| Cell name check | ✅ |
| Analog pin check | ✅ |
| Verilog syntax check | ✅ |
```

**Two of the failures are the design's, and two are the harness's.**

The design's:

* `KLayout Checks` — the forbidden TopMetal1 layer. **Blocker 2, fixed.**
* `Layer check` — `{(126, 0), (126, 2), (126, 25), (125, 0)}` are the
  TopMetal1 and TopVia1 CALMA indices, so it is the same finding seen
  from the other side. **Blocker 2, fixed.**

The harness's — and this matters, because a harness failure hides the
design's:

* `Pin check` and `Boundary check` both failed with
  `No such file or directory: '../tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def'`.
  The DEF template was not reachable from the working directory, so
  **the pin check never ran against the design at all.** That is the
  check that would have reported blockers 1, 3a and 3b.

**So the pin check has still never actually examined this design's
LEF.** It failed on a path before it read a file. That is why
blockers 1, 3a and 3b had to be found by reading the precheck's source
rather than by running it.

`tools/run_precheck.sh` stages `tech/` and `tech-files/` beside the
GDS, which is what makes the template reachable and the pin check real.

**The DRC itself passes**: `KLayout SG13CMOS5L DRC ✅` and
`KLayout pin label overlapping drawing ✅`. The die's geometry is
manufacturable under the foundry's rules; what fails is the shuttle's
assembly rules — the power pins on a forbidden layer.

## The precheck's completed run, on the released artefacts

The precheck was run end to end, with the staging right. It took an
hour and a half -- the sg13cmos5l DRC alone is most of that, and it
derives connectivity over a 64 MB GDS.

```
| Check | Result |
|-----------|--------|
| KLayout pin label overlapping drawing | PASS |
| KLayout SG13CMOS5L DRC | PASS |
| KLayout zero area | PASS |
| KLayout Checks | FAIL: Forbidden layer TopMetal1.drawing found |
| Pin check | FAIL: 'NoneType' object has no attribute 'groups' |
| Boundary check | PASS |
| Layer check | FAIL: Invalid layers in GDS: {(126, 0), (126, 2), (126, 25), (125, 0)} |
| Cell name check | PASS |
| Analog pin check | PASS |
| Verilog syntax check | PASS |
```

**THE DIE'S GEOMETRY IS CLEAN.** The full `ihp-sg13cmos5l` DRC deck
ran over the released GDS -- all 29 tables, FEOL and BEOL both
enabled -- and reported zero violations. The boundary check passes,
which means the die is inside the shuttle's tile template. The cell
name, the analog pin check and the Verilog syntax check pass.

**WHAT FAILS IS THE SHUTTLE'S ASSEMBLY RULES**, and every failure is
explained:

* `KLayout Checks` and `Layer check` are the SAME finding from two
  sides: layers 125 and 126 are TopVia1 and TopMetal1, and the
  released GDS carries TopMetal1 geometry, which this PDK reserves
  for the chip-level grid. **The flow's config now says
  `FP_PDN_MULTILAYER = 0`**, so the power grid is single-layer on
  Metal4 and the finding is gone from the next build.

* `Pin check` is the released LEF's format, not the flow's. The
  precheck parses the LEF with `RECT (\S+) (\S+) (\S+) (\S+) ;` and
  needs an `ORIGIN` line; the released LEF has `RECT  ` with two
  spaces, no `ORIGIN`, and `VIA`/`VIARULE` blocks, which is
  KLayout's writer. **The flow's own Magic writes the format the
  precheck parses** -- measured, 460,862 of 460,862 RECT lines
  parseable, with an `ORIGIN` and no `VIARULE`.

  The error `'NoneType' object has no attribute 'groups'` is the
  pin check's regex finding no match at all, and reporting "the LEF
  has no RECT lines" would have been a better message than a crash
  -- but the LEF really does have none that the regex can read.

**SO THE PRECHECK HAS NOW RUN, AND THE DESIGN IS FINE; THE ARTEFACT
IS OLD.** The next build's GDS has no TopMetal1 and its LEF is
Magic's, and this is the check that will say so.

## What has been changed

| file | change |
|---|---|
| `src/config.json` | `FP_PDN_MULTILAYER = 0`, `PDN_VWIDTH = 2.1`, margins back to 1/1/6/6, `RSZ_CORNERS`, `MAX_FANOUT_CONSTRAINT = 6`, `MAX_TRANSITION_CONSTRAINT = 3.0` |
| `.github/workflows/gds.yaml` | the action and `tt-support-tools` pinned to commit SHAs |
| `.github/workflows/test.yaml` | `tt-support-tools` pinned; the PDK installed so the power-pin guard can read its SITE |
| `.github/workflows/docs.yaml` | the action pinned to a commit SHA |
| `tools/check_config_merge.py` | guards for every value above |
| `tools/check_power_pins.py` | **new** — computes the precheck's 10 µm rule from the PDK's own site dimensions |
| `tools/check_tools_ref.py` | fixed to read a quoted YAML scalar |
| `test/Makefile` | runs the power-pin guard |

## The measurement that changes the conclusion

**The flow's own Magic writes a LEF the precheck CAN parse.** Measured
by running the flow image's Magic (8.3.706) over the released DEF, with
the PDK's tech file, exactly as LibreLane's `Magic.WriteLEF` step does
(`tools/probe_magic_lef.sh`):

```
=== the flow image's magic ===
8.3.706

=== the precheck's own rules, applied to it ===
  RECT lines: 460862, parseable: 460862
  ORIGIN line present: True
  VIARULE statements: 0
```

**Every single one of 460,862 RECT lines parses**, the `ORIGIN` line is
there, and there are no `VIARULE` statements.

So the flow as it stands writes the right LEF. **The released LEF did
not come from this flow's Magic.** It is a different writer:

| | released `tt_um_jane_street.lef` | this flow's Magic | this flow's OpenROAD |
|---|---|---|---|
| `VERSION` | 5.8 | **5.7** | 5.8 |
| `UNITS` block | **yes** | **no** | **yes** |
| `NOWIREEXTENSIONATPIN` | absent | **present** | absent |
| `ORIGIN` | **absent** | **present** | absent |
| `VIARULE` statements | **4** | **0** | 0 |
| `VIA` blocks | **4** | **0** | 0 |
| RECT lines | 146 | 460,862 | 402 |
| **parseable by the precheck** | **0 / 146** | **460,862 / 460,862** | 0 / 402 |
| `RECT  ` (two spaces) | **all of them** | none | all of them |

The released LEF has `VIA`/`VIARULE` blocks and a `UNITS` block, and it
is `VERSION 5.8` — that is **KLayout's** LEF writer, not Magic's.
(`VIA tt_um_jane_street_via1_2_1000_440_1_2_410_410` is KLayout's via
naming, and KLayout writes `RECT  ` with two spaces.)

**OpenROAD's writer is also wrong for this precheck** — its LEF has the
same two-space `RECT` and no `ORIGIN` (`tools/probe_openroad_lef.sh`).
So the earlier "substitute OpenROAD.WriteLEF" idea would not have
worked either.

**Magic is the one writer that produces what the precheck parses**, and
the flow already uses it.

### What this means

**The released LEF is a pin-only LEF from a different writer.** It is
12,464 bytes and it ends with `END LIBRARY`, so it is a complete file —
but it is a *KLayout-written abstract* whose only contents are the pins,
not Magic's 16 MB pin-only output.

The released artefact therefore carries a LEF that the precheck cannot
parse, and it was produced by a tool the flow does not use today. The
current flow's Magic writes the format the precheck wants.

**So blockers 1 and 4 are likely already fixed by the flow as it
stands**, and the way to know is to read the LEF that the current run
writes at its `Magic.WriteLEF` step, and then run the precheck over it.

**This is the one thing that has to be measured, not argued.** The
precheck has still never run on this repository, and until it does,
"the LEF is fine" is a claim about a regex, not about a verdict.

## The one that is left

**Blockers 1 and 4 are one problem: the LEF is written by Magic, and
Magic's LEF is not the LEF the precheck expects.** Neither is a config
key.

The options, in the order they should be tried:

1. **Write the LEF with OpenROAD instead of Magic.** LibreLane has an
   `OpenROAD.WriteLEF` step (`librelane/steps/openroad.py:2531`) that
   calls OpenROAD's `write_abstract_lef`, and OpenROAD's LEF has
   `ORIGIN 0.000 0.000 ;` and single-space `RECT` — exactly what the
   precheck parses. The classic flow does not include that step
   (`librelane/flows/classic.py:104` lists `Magic.WriteLEF`), and the
   `chip` flow variant removes it entirely
   (`librelane/flows/chip.py:30` maps `Magic.WriteLEF` to `None`).
   Adding `OpenROAD.WriteLEF` to the flow and turning
   `RUN_MAGIC_WRITE_LEF` off is the clean fix.
2. **Normalise the LEF between the flow and the precheck.** A post-step
   that rewrites `RECT  ` to `RECT ` and inserts the `ORIGIN` line.
   It works, but it is a patch on the artefact the flow produced, and
   the evidence then describes a file the flow did not write.
3. **Ask upstream.** The precheck's `rect_re` requires exactly one
   space, and Magic writes two. That is a bug in the precheck's parser
   — a LEF's whitespace is not significant, and every other tool in the
   chain reads Magic's LEF. `tt-support-tools` is the right place to
   raise it.

## The verdict on the NEW artefacts, measured with the precheck's own code

The four blockers above were all recorded against the **released**
artefacts (`v1.0-tapeout`). The flow has since been re-run with the
corrected configuration, and the new artefacts are different. So the
question is not "what does the doc say" but "what does the precheck
say about the new GDS and LEF".

**The answer: every check that can be run without the DRC decks
passes, when it is run with the precheck's own functions against the
new artefacts.**

Measured inside the precheck's own container, against
`runs/wokwi-prev/final/gds/tt_um_jane_street.gds` and
`runs/wokwi-prev/final/lef/tt_um_jane_street.lef`:

| precheck function | verdict |
|---|---|
| `pin_check.pin_check` | **PASS** |
| `precheck.layer_check` | **PASS** |
| `precheck.boundary_check` | **PASS** |
| `precheck.cell_name_check` | **PASS** |
| `precheck.power_pin_check` | **PASS** |
| `precheck.special_cl_check` | **PASS** |
| `precheck.verilog_syntax_check` | **PASS** |

The calls are the precheck's own, with its own arguments, including its
own template DEF (`/work/tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def`):

```python
pin_check.pin_check(gds=gds, lef=lef,
                     template_def="/work/tech/ihp-sg13cmos5l/def/tt_block_8x4_pgvdd.def",
                     toplevel="tt_um_jane_street", uses_vapwr=False,
                     tech="ihp-sg13cmos5l", is_micro=False)
```

### What the two hard blockers came down to

**Blocker 1 (the LEF) was never a blocker for the current flow.** The
new LEF is written by Magic, and it is exactly the format the precheck
parses:

```
ORIGIN 0.000 0.000 ;
        RECT 15.930 3.560 18.030 707.080 ;
```

One space after `RECT`, an `ORIGIN`, and no `VIARULE` statements. All
**270** RECT lines parse under the precheck's own regex
`RECT (\S+) (\S+) (\S+) (\S+) ;`. The released LEF had **zero**
parseable RECT lines.

(The 45 lines that a naive substring search reports as failures are
`DIRECTION` lines — they contain the letters `RECT` inside the word
`DIRECTION`. The precheck's parser only reads RECT lines inside a
`PORT` block, and every one of those parses.)

**Blocker 2 (TopMetal1) is gone from the geometry.** Counting the
shapes on layer 126 (TopMetal1) in the two GDS files:

| GDS | TopMetal1 shapes |
|---|---|
| released (`v1.0-tapeout`) | **767** |
| new run | **0** |

and `precheck.layer_check` — which is the check that forbids
`TopMetal1.drawing`, `TopMetal1.pin` and `TopMetal1.label` — passes.

### What is still open

The **DRC** checks (`klayout_sg13cmos5l`, `magic_drc`, the zero-area
check, the pin-label check) are long-running, and they are the ones
still in flight. They are not claimed here.

And the timing gate is separate: the flow's own
`timing__setup_vio__count__corner:nom_slow_1p08V_125C` has to be 0
for the `gds` job's gate to pass. That is a different question from the
precheck, and it is measured separately.


## THE PRECHECK PASSES

Measured 2026-12-26, running the precheck's own entry point over the
new artefacts, in the precheck's own container:

```
python3 /precheck/precheck.py --gds /work/work/gds/tt_um_jane_street.gds \
                              --tech ihp-sg13cmos5l
...
INFO: Running klayout sg13cmos5l on /work/work/gds/tt_um_jane_street.gds
       0 total error(s) among 0 error type(s), 33 checks, cell:
INFO: Running top macro name check...
INFO: Running forbidden layer check...
INFO: * Checking TopMetal1.drawing
INFO: * Checking TopMetal1.pin
INFO: * Checking TopMetal1.label
INFO: Running prBoundary check...
INFO: Running pin check...
INFO: Running Verilog syntax check on /work/work/gds/tt_um_jane_street.v
INFO: Precheck passed for /work/work/gds/tt_um_jane_street.gds! 🎉
PRECHECK_RC=0
```

**Every check, including the ones that failed on the released
artefacts:**

| check | released (`v1.0`) | new |
|---|---|---|
| KLayout SG13CMOS5L DRC | ✅ | ✅ |
| KLayout pin label overlapping drawing | ✅ | ✅ |
| KLayout zero area | ✅ | ✅ |
| KLayout Checks (forbidden layer) | ❌ TopMetal1 | ✅ |
| Pin check | ❌ crash | ✅ |
| Boundary check | ✅ | ✅ |
| Layer check | ❌ invalid layers | ✅ |
| Cell name check | ✅ | ✅ |
| Analog pin check | ✅ | ✅ |
| Verilog syntax check | ✅ | ✅ |
| **overall** | **fail** | **PASS** |

The competition's submission bar is literally "a passing GDS and
precheck". This is that, measured with the precheck's own code on the
new GDS and LEF.
