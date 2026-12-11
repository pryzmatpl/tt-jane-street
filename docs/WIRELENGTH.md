# The net spans, the repair's cap, and where the config actually comes from

## The design's net spans, measured

From the global router's own guide (`after_grt.guide`), for the run with
the clustering off. The DEF says `UNITS DISTANCE MICRONS 1000`, so the
guide's coordinates are in **nanometres** and every length has to be
divided by 1000 before it means anything.

The length of a net is the distance between the furthest apart points of
its route -- the bounding-box diagonal.

| percentile | net span |
|---|---|
| p50 | **22.8 µm** |
| p75 | 42.0 µm |
| p90 | 122.4 µm |
| p95 | 287.5 µm |
| p99 | 473.3 µm |
| max | 1,462.1 µm |

And how many nets are over a given cap:

| cap | nets over it | share |
|---|---|---|
| 100 µm | 5,687 | 11.0% |
| **200 µm** | **4,213** | **8.2%** |
| 300 µm | 2,393 | 4.6% |
| 500 µm | 436 | 0.8% |
| 1,000 µm | 26 | 0.1% |

The die is 1,724.16 × 710.64 µm, so the longest net crosses most of it.

### The earlier figure was wrong by a factor of a thousand

The previous note said the median net spans "19,440 µm" and that the
repair's cap should be "50,000 µm". Both came from reading the guide's
nanometres as microns. At a 50,000 µm cap **nothing** is selected --
every net in this design is under 1,500 µm long -- so the repair would
have been a no-op, which is exactly what was observed ("inserted 7
buffers in 19 nets").

**200 µm** is the right cut: it selects the 8.2% long tail, which is
where the congestion lives, and leaves the other 92% of the design alone.

## The repair's two attempts, and why they were not comparable

**The first** (`d5ed4df`, then reverted by `d339d2f`): cap 200 µm, and
the fanout constraint still in place. Result: 7 buffers inserted in 19
nets, and Metal3 left at exactly 103.39% -- the same over-capacity
number as before. The repair did essentially nothing.

**The second** (now running): cap 200 µm, the fanout constraint actually
removed, the post-GRT resizer timing on as well, and the clock
clustering back on.

The difference that matters is not the cap -- both were 200 µm. It is
that the first attempt's `repair_design` ran with `set_max_fanout 10` in
force, so the resizer could not insert the buffers it wanted without
violating a constraint that was itself part of the problem.

## And the constraint was never actually removed

This is the finding that invalidates an earlier conclusion, so it is
worth stating plainly.

`MAX_FANOUT_CONSTRAINT` was removed from the config by removing the
KEY. That does not remove the constraint.

The PDK declares it with `pdk=True`:

```python
Variable(
    "MAX_FANOUT_CONSTRAINT",
    int,
    "The max load that the output ports can drive to be used as a constraint on Synthesis and CTS.",
    units="cells",
    deprecated_names=["SYNTH_MAX_FANOUT"],
    pdk=True,
)
```

and the PDK's own config sets it:

```
ihp-sg13cmos5l/libs.tech/librelane/sg13cmos5l_stdcell/config.tcl:59
    # FIXME: A bit random ... from sky130
    set ::env(MAX_FANOUT_CONSTRAINT) 10
```

Every step's `_env.tcl` carried `set ::env(MAX_FANOUT_CONSTRAINT) 10`,
whatever the project's config said. So **every run so far has had the
fanout constraint**, and the measurement that "removing it made no
difference" was measuring nothing.

### How the precedence works, precisely

`librelane/config/config.py`:

```python
pdk_env = TclUtils._eval_env_file(seed_config, pdk_config_path)   # PDK's tcl
full_env = migrate_old_config(TclUtils._eval_env_file(pdk_env, scl_config_path))
...
raw.update(kwargs)      # the user's config, last
```

The PDK's `config.tcl` is evaluated with the seed config as the starting
environment, so `set ::env(MAX_FANOUT_CONSTRAINT) 10` overwrites
whatever was there. The **user's** config is applied afterwards, by
`raw.update(kwargs)` -- so the user's value wins.

Which means the key has to be **present** with the value the user wants.
Omitting it leaves the PDK's 10 in place.

### The value that removes it

`base.sdc` calls it unconditionally:

```tcl
set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
```

so `null` would serialise to an empty Tcl value and break the SDC.
**`0`** is OpenROAD's "no limit" for `set_max_fanout`, and it is what
the config now carries.

## Where the config comes from, and why hand-editing the merged file is pointless

`tt-support-tools/project.py`:

```python
def create_merged_config(self):
    config = read_config("src/config")
    user_config = read_config("src/user_config")
    write_config(override_config(config, user_config), "src/config_merged")
```

and `override_config` ends in `config.update(overrides)` -- so
`src/user_config.json` wins over `src/config.json`.

And `src/user_config.json` is **regenerated** by the runner on every
run:

```bash
rm -f src/user_config.json src/config_merged.json
python3 tt-support-tools/tt_tool.py --create-user-config --pdk ihp-sg13cmos5l
```

So `src/config_merged.json` is a build artefact, and any value that is
not in `src/config.json` -- or in the TT tech map that
`librelane_user_config()` builds `user_config.json` from -- is lost.

**The config that counts is `src/config.json`.**

## What is now running

| variable | value | why |
|---|---|---|
| `MAX_FANOUT_CONSTRAINT` | `0` | the PDK's 10 is overridden; zero is "no limit" |
| `MAX_TRANSITION_CONSTRAINT` | `null` | the PDK does not set it |
| `CTS_SINK_CLUSTERING_ENABLE` | `true` | automatic clustering measured 1.5 points worse on Metal3 |
| `RUN_POST_GRT_DESIGN_REPAIR` | `true` | the only step that can see where the congestion is |
| `GRT_DESIGN_REPAIR_MAX_WIRE_LENGTH` | `200` | the measured 8.2% long tail |
| `RUN_POST_GRT_RESIZER_TIMING` | `true` | the resizer after global routing, where the parasitics are known |

Verified in the generated `src/config_merged.json` before the flow
started.
