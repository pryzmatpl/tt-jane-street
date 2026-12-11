#!/usr/bin/env bash
# Read the fill spacing and minimum width for every layer, from the PDK's own
# rule file, so the density profile states the PDK's numbers rather than the
# other IHP variant's.
#
# The fill spacing differs between IHP SG13G2 and SG13CMOS5L for some layers
# (the sg13g2 profile documents 0.42 um on Activ and the metals, 0.80 um on
# GatPoly, 3.00 um on the TopMetals), so it cannot be copied across.
set -uo pipefail

RULE=/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l/libs.tech/klayout/tech/drc/rule_decks/sg13cmos5l_tech_default.json

node -e '
const r = require(process.argv[1]).drc_rules;
const want = [
  "AFil_space","AFil_size_x","AFil_size_y","AFil_offset",
  "GFil_space","GFil_size_x","GFil_size_y","GFil_offset",
  "MFil_space","MFil_size_x","MFil_size_y","MFil_offset",
  "TM1Fil_space","TM1Fil_size_x","TM1Fil_size_y","TM1Fil_offset",
  "AFil_g","AFil_g_w","GFil_g","MFil_h","MFil_h_w","MFil_a","MFil_b",
  "TM1Fil_a","TM1Fil_b","TM1Fil_c","TM1Fil_d","TM1Fil_e","TM1Fil_f","TM1Fil_g",
];
for (const k of want) {
  if (k in r) console.log("  " + k.padEnd(16) + JSON.stringify(r[k]));
}
console.log("--- any TM1Fil_g / density-relevant ---");
for (const k of Object.keys(r).filter(k => /^TM1Fil/.test(k))) {
  console.log("  " + k.padEnd(16) + JSON.stringify(r[k]));
}
' "$RULE" 2>&1 | head -60
