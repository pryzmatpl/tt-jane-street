"""Measure the Jane Street design's routing demand the way the guide records it.

## Why this is separate from the planner

OpenROAD's own congestion report is in ITS units: a layer's "Resource" and
"Demand" are counts of tracks it allocated, which come from the router's
internal grid. The guide file records GEOMETRY -- a box per segment, per
layer -- and those boxes are bounding boxes, not track occupancy.

So the two cannot be added together, and a job built by pretending the
guide's geometry is OpenROAD's grid produces a confident wrong answer. The
implied unit differs per layer (about 18,744 db-units per track on Metal2,
11,887 on Metal3, 8,514 on Metal4), which is the proof that they are
different quantities.

## What this measures instead

A like-for-like number: for each layer, the total DEMAND in the guide's own
geometry -- the sum over every net of the length of its segments on that
layer, and the number of tracks it would occupy at the layer's pitch.

That number is comparable to the PLAN's number, because the planner's
demand is also a sum of net spans per layer. So the comparison the GPU
router makes is: given the demand the design actually has, which layer
assignment would balance it?

And it is compared to the GUIDE's own balance, which is what OpenROAD
chose. Both are measured the same way, so the difference between them is
the GPU router's contribution, in the same units.

## The track count

The planner's track count has to cover the largest layer's demand, or a
net's span is clamped and the measurement is wrong. It is therefore set to
the largest per-layer demand plus a margin.
"""

from __future__ import annotations

import argparse
import json
import sys
from collections import defaultdict

sys.path.insert(0, __file__.rsplit("/", 1)[0])
from extract_guide_job import read_guide  # noqa: E402

# The routing pitch of each layer, in microns, from the PDK's own LEF.
PITCH_UM = {"Metal1": 0.48, "Metal2": 0.48, "Metal3": 0.48, "Metal4": 0.48}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("guide", help="OpenROAD's after_grt.guide")
    parser.add_argument("output", help="the job JSON to write")
    parser.add_argument("--db-units", type=int, default=1000, help="database units per micron")
    parser.add_argument("--margin", type=float, default=1.2, help="track-count margin")
    args = parser.parse_args()

    per_net, layer_order = read_guide(args.guide)
    if not per_net:
        print("no nets read from the guide", file=sys.stderr)
        return 1

    # The demand per layer, in TRACKS: each segment's length divided by the
    # layer's pitch.
    demand = defaultdict(float)
    net_tracks = {}
    for name, layers in per_net.items():
        total = 0.0
        for layer, boxes in layers.items():
            pitch = PITCH_UM.get(layer, 0.48)
            for x0, y0, x1, y1 in boxes:
                length_um = max(abs(x1 - x0), abs(y1 - y0)) / args.db_units
                tracks = length_um / pitch
                demand[layer] += tracks
                total += tracks
        net_tracks[name] = total

    # The guide's own balance: the demand as a fraction of the total.
    grand = sum(demand.values()) or 1.0

    print("  the guide's demand, in tracks")
    for layer in layer_order:
        print(f"    {layer:8} {demand[layer]:>12.1f} tracks   {100*demand[layer]/grand:>6.2f}% of the total")

    # The planner's track count: the largest layer's demand, with margin.
    tracks = int(max(demand.values(), default=1024) * args.margin) + 1

    longest = max(net_tracks.values(), default=1.0)
    nets = []
    for name, total in net_tracks.items():
        nets.append(
            {
                "startTrack": 0.0,
                "spanTracks": max(1.0, total),
                "criticality": round(min(1.0, total / longest), 4),
                "legalLayers": list(range(len(layer_order))),
            }
        )

    job = {
        "schemaVersion": "photonip.gpu-route-job/v1",
        "numLayers": len(layer_order),
        "numTracks": tracks,
        "capacityPerTrack": 1.0,
        "layers": layer_order,
        "layerCapacity": [round(demand[layer], 1) for layer in layer_order],
        "iterations": 64,
        "eta": 0.35,
        "nets": nets,
    }

    with open(args.output, "w") as handle:
        json.dump(job, handle)

    print()
    print("  net count   :", len(nets))
    print("  track count :", tracks)
    print("  written     :", args.output)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
