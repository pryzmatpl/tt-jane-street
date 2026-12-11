"""Turn OpenROAD's global-routing guides into a GPU-router job.

## Why this exists

The Jane Street flow jams at global routing: Metal3 is at 103.39% and the
detailed router then dies with "Guide is not connected to design". The
guides OpenROAD wrote (`after_grt.guide`) record, for every net, the
layers it was assigned and the box each segment occupies.

That is the input the GPU planner wants: nets, their track spans, their
criticality, and the capacity each layer has. So the guide is read, the
per-net demand per layer is accumulated, and a job is written.

The layer names in the guide are the PDK's layer names. The planner works
in layer INDICES, so the guide's layers are mapped onto 0..N-1 in the
order they appear -- which is also the order the capacity numbers must be
given in.

## The criticality

OpenROAD's guide does not carry criticality, so it is derived from the
net's total segment length: a net that spans more tracks is harder to
route elsewhere, and the planner should move it less readily. The mapping
is monotone and bounded, and it is stated here rather than hidden in a
constant.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict

NET = re.compile(r"^(\S+)$")
BOX = re.compile(r"^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\S+)\s*$")


def read_guide(path):
    """The guides: net -> layer -> the boxes on that layer.

    The layer ORDER is the order the layers first appear, which is the
    order the capacity numbers must be given in.
    """
    per_net = defaultdict(lambda: defaultdict(list))
    layer_order = []
    seen = set()

    net = None
    in_body = False

    with open(path, "r", errors="replace") as handle:
        for line in handle:
            stripped = line.strip()
            if not stripped:
                continue
            if stripped == "(":
                in_body = True
                continue
            if stripped == ")":
                in_body = False
                net = None
                continue
            if in_body and net is not None:
                box = BOX.match(line)
                if box:
                    x0, y0, x1, y1 = (int(box.group(i)) for i in range(1, 5))
                    layer = box.group(5)
                    if layer not in seen:
                        seen.add(layer)
                        layer_order.append(layer)
                    per_net[net][layer].append((x0, y0, x1, y1))
                continue
            if not in_body:
                candidate = NET.match(stripped)
                if candidate:
                    net = candidate.group(1)

    return per_net, layer_order


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("guide", help="OpenROAD's after_grt.guide")
    parser.add_argument("output", help="the job JSON to write")
    parser.add_argument(
        "--capacity",
        default="",
        help="comma-separated capacity per layer, in layer order",
    )
    parser.add_argument("--tracks", type=int, default=0, help="the track count per layer")
    parser.add_argument("--db-units", type=int, default=1000, help="database units per micron")
    args = parser.parse_args()

    per_net, layer_order = read_guide(args.guide)
    if not per_net:
        print("no nets read from the guide", file=sys.stderr)
        return 1

    print("nets            :", len(per_net))
    print("layers, in order:", layer_order)

    # The capacity per layer. Either given, or derived from the guide's
    # own geometry: the extent of the area each layer covers.
    if args.capacity:
        capacities = [float(c) for c in args.capacity.split(",")]
    else:
        capacities = []
        for layer in layer_order:
            xs = []
            ys = []
            for nets in per_net.values():
                for box in nets.get(layer, []):
                    xs.append(box[0])
                    ys.append(box[1])
            if xs and ys:
                width = (max(xs) - min(xs)) / args.db_units
                height = (max(ys) - min(ys)) / args.db_units
                capacities.append(max(width, height))
            else:
                capacities.append(1.0)

    # The capacity list must cover EVERY layer the guide mentions, in the
    # guide's own order. A shorter list silently shifts the capacities
    # onto the wrong layers, which is the kind of mistake that produces a
    # confident, wrong answer.
    if len(capacities) != len(layer_order):
        print(
            f"the capacity list has {len(capacities)} entries but the guide "
            f"uses {len(layer_order)} layers: {layer_order}",
            file=sys.stderr,
        )
        return 1

    # The per-net job entries. The track span is the net's extent on its
    # WIDEST layer, which is the demand it places on that layer.
    nets = []
    longest = 0.0
    for name, layers in per_net.items():
        span = 0.0
        for boxes in layers.values():
            for x0, y0, x1, y1 in boxes:
                span = max(span, abs(x1 - x0), abs(y1 - y0))
        longest = max(longest, span)
        nets.append({"name": name, "span": span / args.db_units})

    # The criticality: the net's span relative to the longest span in the
    # design, mapped into 0..1.
    for net in nets:
        net["criticality"] = round(min(1.0, net["span"] / longest) if longest else 0.5, 4)

    # The track count the planner uses.
    #
    # The planner works in TRACKS: a net occupies the tracks its span
    # covers, and a layer's usage is the demand on its tracks divided by
    # the capacity per track. So the track count has to be the layer's
    # TRACK BUDGET, not an arbitrary number -- a net's span is measured
    # in tracks, and the planner clamps spans to the track count.
    #
    # OpenROAD reports the budget as the layer's "Resource". The largest
    # layer's budget is the track count, and every layer's usage is then
    # measured against its own capacity.
    if args.tracks:
        tracks = args.tracks
    elif capacities:
        tracks = int(max(capacities))
    else:
        tracks = 1024

    job = {
        "schemaVersion": "photonip.gpu-route-job/v1",
        "numLayers": len(layer_order),
        "numTracks": tracks,
        "capacityPerTrack": 1.0,
        "layers": layer_order,
        "layerCapacity": capacities,
        "iterations": 64,
        "eta": 0.35,
        "nets": [
            {
                "startTrack": 0.0,
                "spanTracks": max(1.0, net["span"]),
                "criticality": net["criticality"],
                "legalLayers": list(range(len(layer_order))),
            }
            for net in nets
        ],
    }

    with open(args.output, "w") as handle:
        json.dump(job, handle)

    print("layer capacity  :", [round(c, 1) for c in capacities])
    print("written         :", args.output)
    print("net count       :", len(job["nets"]))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
