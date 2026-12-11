# The congestion went to zero

The run with the corrected configuration: the fanout constraint actually
removed, the post-GRT design repair on with a cap measured against this
design's net spans, the post-GRT resizer timing on, and the clock's sink
clustering back on.

## The global router's report

| layer | before | **after** |
|---|---|---|
| Metal2 | 90.41% | **73.50%** |
| Metal3 | 94.47% | **76.69%** |
| Metal4 | 62.88% | **29.45%** |
| **total** | **83.32%** | **62.10%** |
| congestion units | 10,601 | **0 / 0 / 0** |
| routed nets | 50,699 | 43,183 |
| clock nets | 1,400 | 641 |

**Zero congestion units on every layer.** That is the first time this
design has had none.

## And it holds after the post-GRT repair and the post-GRT resizer

The repair and the resizer run after that report, and they re-run global
routing themselves, so the number that matters is theirs:

| layer | after the resizer |
|---|---|
| Metal2 | 75.10% |
| Metal3 | 78.05% |
| Metal4 | 29.95% |
| **total** | **62.10%** |
| congestion units | **0 / 0 / 0** |
| routed nets | 53,135 |
| total wirelength | 4,391,229 µm |

The resizer inserted **20,071 timing-repair buffers** and 40 hold
buffers, and the congestion stayed at zero while doing it.

## What actually changed, and what did not

**The fanout constraint was never removed before.** The PDK declares
`MAX_FANOUT_CONSTRAINT` with `pdk=True` and its own
`libs.tech/librelane/sg13cmos5l_stdcell/config.tcl` sets it to 10 --
with the PDK's comment "# FIXME: A bit random ... from sky130". Every
step's `_env.tcl` carried `set ::env(MAX_FANOUT_CONSTRAINT) 10` whatever
the project's config said. Removing the key from the config changed
nothing. `0` is what removes it.

The hold buffers went 9,036 -> 9,043, so the constraint was indeed
active in every earlier run, and so was the earlier conclusion -- that
the fanout constraint was not the cause -- measuring nothing.

**The clock's clustering matters, in the opposite direction to the
automatic mode.** With the clustering on, the CTS builds 640 clock
buffers and 641 clock nets, with 9,277 sinks and a 2,035.82 µm average
sink wire length. With OpenROAD's automatic clustering it was 2,325
buffers, 2,326 nets, 10,240 sinks, 2,085.28 µm -- and 1.5 points WORSE
on Metal3.

Fewer, longer nets beat more, shorter nets for congestion: more nets
means more pin access problems and more demand on the layers that carry
them.

**And the repair's cap was wrong by a factor of a thousand.** 50,000 µm
selected nothing -- every net in this design is under 1,500 µm long --
because the guide's coordinates are nanometres and the DEF says
`UNITS DISTANCE MICRONS 1000`. At 200 µm it selects the 8.2% long tail
that carries the congestion.

## Where this leaves the flow

The detailed router is running on a design with **zero congestion units**
for the first time. Previously it worked -- it did not die -- but it
worked slowly: 73 minutes for a first iteration, with `DRT_OPT_ITERS =
64`.

**No GDS yet.** The router has not converged on any run so far. What is
new is that the guides it is given now have room, and that is the
condition for it to converge quickly.
