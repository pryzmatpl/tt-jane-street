# The clock's sink clustering: measured, and it made it slightly worse

## The change

`CTS_SINK_CLUSTERING_ENABLE = false`, and the size and diameter left
unset (commit `80604e5`).

The reason the change was needed at all: the earlier note in the config
believed that omitting `CTS_SINK_CLUSTERING_SIZE` and
`CTS_SINK_CLUSTERING_MAX_DIAMETER` enabled OpenROAD's automatic
clustering. It does not. LibreLane's `cts.tcl` appends them only when
they are set:

```tcl
append_if_exists_argument arg_list CTS_SINK_CLUSTERING_SIZE -sink_clustering_size
append_if_exists_argument arg_list CTS_SINK_CLUSTERING_MAX_DIAMETER -sink_clustering_max_diameter
append_if_flag arg_list CTS_SINK_CLUSTERING_ENABLE -sink_clustering_enable
```

So the options were omitted, OpenROAD fell back to its defaults, and it
said so while doing it:

```
[INFO CTS-0204] A clustering solution was found from clustering size of 8
                 and max clustering diameter of 66.
[INFO CTS-0205] Better solution may be possible if either
                 -sink_clustering_size, -sink_clustering_max_diameter, or
                 both options are omitted to enable automatic clustering.
```

Both warnings in the same run. OpenROAD's advice is about the OPTIONS,
and it cannot be followed by omitting them. The flag is the switch.

## What the automatic mode produced

The clock tree changed shape completely:

| | clustered (size 8, diameter 66) | automatic |
|---|---|---|
| clock buffers created | 1,474 leaf buffers | **2,325** |
| clock nets | 2,263 | **2,325** |
| levels | 4-5 | **5-5** |
| max level | - | **11** |
| fanout distribution | 6 | **4:1398, 5:650** |
| sinks | 9,017 | 10,240 |
| average sink wire length | 2,012 µm | 2,085 µm |
| the CTS-0204/0205 warnings | present | **gone** |

OpenROAD balanced the tree into 11 levels with fanout 4-5 per net instead
of a shallow 4-5 level tree with fanout 6.

## And the congestion went UP

| layer | clustered | automatic |
|---|---|---|
| Metal2 | **90.41%** | 91.13% |
| Metal3 | **94.47%** | 95.65% |
| Metal4 | **62.88%** | 65.55% |
| **total** | **83.32%** | 84.82% |
| congestion units | **10,601** | 11,499 |
| routed nets | **50,699** | 51,644 |
| clock nets | **1,400** | 2,326 |

**The automatic clustering is worse for congestion, by 1.5 points on
Metal3 and 898 congestion units.**

The reason is visible in the numbers: a clustered tree is FEWER, LONGER
nets. An automatic tree is MORE, SHORTER nets -- 2,326 of them instead of
1,400, for the same 10,240 sinks. More nets means more pin access
problems, more wire segments, and more demand on the layers that carry
them.

So OpenROAD's own advice, which is about clock tree QUALITY -- a
balanced tree with lower skew and shorter sink wires -- is not advice
about routing congestion, and here the two pull in opposite directions.
The automatic tree has 73 µm SHORTER average sink wire length and worse
congestion, which is the trade stated plainly.

## What this means for the build

Metal3 is still under capacity at 95.65%, so the flow is not worse off
than the run that reached the detailed router. But it has less headroom,
and the detailed router is the step that has to converge.

**The clustering change is worth reverting.** It was made on the belief
that OpenROAD's automatic mode would help; measured, it does not, and
the clustered configuration has 1.5 points more Metal3 headroom and 898
fewer congestion units. That is a measured fact, not a preference.

## What was NOT the cause, so it is not worth trying next

- **The clock's share of the demand.** It is 5.04% of Metal3's demand
  and 5.51% of all of it. The signal nets are 95%. A clock tree on fewer
  layers would buy a twentieth of what is needed.
- **The layer assignment.** The GPU planner's plan, given OpenROAD's own
  guide, had a 42.61% worst layer against the guide's own 39.55%.
- **The netlist's size.** The resizer inserted 9,017 hold buffers with
  the fanout constraints and 9,027 without; the netlist went 55,180 ->
  50,856 cells. Almost the same, and the congestion moved 8.6 points
  anyway. So the netlist's size is not the discriminator, and the
  buffers are not the cause.

**What IS left**, and it is the one thing every measurement points at:
the detailed router does not converge, and it does not converge because
the guides it is given leave it no room. The clustering experiment shows
the guides' SHAPE matters enormously -- 1.5 points of Metal3 and 898
congestion units from a change that touches only the clock tree.

The lever that has not been pulled: the **post-GRT design repair**, which
is the only step in the flow that runs the resizer AFTER global routing,
so it is the only one that can see where the congestion actually is and
split a net there. It was removed in `d339d2f` because it inflated the
netlist and did not close the routing -- and it was tried with the
fanout constraints still in place, which this document shows were part
of the problem. The combination has not been tried.
