#!/usr/bin/env bash
# Do the IHP SG13G2 density limits that photonip uses match what the
# SG13CMOS5L PDK's own deck says?
#
# The Jane Street die is built against ihp-sg13cmos5l, but photonip only
# carries a density profile for ihp-sg13g2. The die is therefore DETECTED as
# sg13g2 and measured against sg13g2's numbers.
#
# The layer numbers are the same across the SG13 family (Activ 1, GatPoly 5,
# Metal1 8, Metal2 10, Metal3 30, Metal4 50, TopMetal1 126), so the numbers
# are usable. What has to be checked is whether the LIMITS and the WINDOW are
# the same, because a die measured with the wrong ceiling is a real error even
# when the layer numbers agree.
#
# This reads the PDK's OWN rule file and compares it, key by key, against the
# limits photonip's sg13g2 profile declares.
set -uo pipefail

PKG=/home/node/.jaisiu/workspace/jaisiu/packages/photonip
RULE=/home/node/.jaisiu/workspace/tt-pdk-ci/ihp-sg13cmos5l/libs.tech/klayout/tech/drc/rule_decks/sg13cmos5l_tech_default.json

echo "=== the sg13cmos5l deck's density rules ==="
node -e '
const r = require(process.argv[1]).drc_rules;
for (const k of ["AFil_g","AFil_g_w","GFil_g","MFil_h","MFil_h_w","MFil_a","MFil_b","TM1Fil_a","TM1Fil_b"]) {
  console.log("  " + k.padEnd(12) + JSON.stringify(r[k]));
}
' "$RULE" 2>&1

echo
echo "=== what photonip's sg13g2 profile declares ==="
cd "$PKG" || exit 1
node -e '
const m = require(process.argv[1]);
const p = m.IHP_SG13G2_DENSITY_PROFILE;
console.log("  window_um =", p.windowUm);
for (const l of p.layers) {
  console.log("  " + l.name.padEnd(10) + "min=" + l.min + " max=" + l.max);
}
' "$PKG/dist/pdk/density-profile.js" 2>/dev/null || {
  echo "  (reading from the source instead)"
  grep -nE "name: \"|min: |max: |WINDOW_UM = " src/pdk/density-profiles/ihp-sg13g2.ts | head -40
}
