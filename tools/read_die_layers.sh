#!/usr/bin/env bash
# Which GDS layers does the Jane Street die actually carry?
#
# The die is detected as ihp-sg13g2 because that was the only IHP profile
# registered, and the SG13 variants share their metal layer numbers. The way
# to tell the variants apart is a layer that exists in only one of them --
# and the die has to carry it.
set -uo pipefail

PKG=/home/node/.jaisiu/workspace/jaisiu/packages/photonip
GDS=/home/node/.jaisiu/workspace/release/tt_um_jane_street/gds/tt_um_jane_street.gds

cd "$PKG" || exit 1

node --input-type=module -e '
import fs from "node:fs";
const { readGds } = await import("./src/gds/writer.ts");
const buf = fs.readFileSync(process.argv[1]);
const parsed = readGds(buf);
const layers = new Map();
for (const cell of parsed.cells) {
  for (const el of cell.elements) {
    const k = el.layer + "/" + (el.datatype ?? 0);
    layers.set(k, (layers.get(k) ?? 0) + 1);
  }
}
console.log("drawn layer/datatype pairs:");
for (const [k, v] of [...layers.entries()].sort()) console.log("  " + k.padEnd(10) + v);
' "$GDS" 2>&1 | head -50
