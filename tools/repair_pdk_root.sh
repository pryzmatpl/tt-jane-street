#!/usr/bin/env bash
# Repair the PDK root: the SG13CMOS5L tree is DERIVED, and its derivation is
# incomplete.
#
# The sg13cmos5l tree carries 611 SYMLINKS that point at a sibling
# `ihp-sg13g2` tree. Those links are relative, and resolve to
# `<pdk-root>/ihp-sg13g2/...` at the same depth as the sg13cmos5l tree.
#
# The sg13cmos5l tree was copied here WITHOUT its sibling, so every one of
# those 611 links dangles. Most of them are xyce/ spice models and do not
# affect the layout flow. ONE does: the LVS deck's
# `rule_decks/sram_integration.lvs` include, which is why the LVS deck fails
# with "Unable to open file ... sram_integration.lvs" before it compares
# anything.
#
# A complete ihp-sg13g2 tree exists elsewhere on this host with zero broken
# links. This script puts it in the place the links expect.
#
# It is a PDK-ASSEMBLY repair. It does not modify the design, the netlist or
# the GDS.
set -uo pipefail

ROOT="${DST_ROOT:-/home/node/.jaisiu/workspace/tt-pdk-ci}"
SRC_G2="${SRC_G2:-/home/node/.jaisiu/workspace/.pdkroot2/ihp-sg13g2}"
TARGET="$ROOT/ihp-sg13g2"

echo "=== before ==="
echo "  broken links in sg13cmos5l: $(find "$ROOT/ihp-sg13cmos5l" -xtype l 2>/dev/null | wc -l)"
echo "  sibling sg13g2 present: $([ -d "$TARGET" ] && echo yes || echo NO)"

if [ ! -d "$SRC_G2" ]; then
  echo "no source tree at $SRC_G2"
  exit 1
fi

echo
echo "=== install the sibling where the links expect it ==="
rm -rf "$TARGET"
cp -a "$SRC_G2" "$TARGET"
echo "  copied $SRC_G2 -> $TARGET"

echo
echo "=== after ==="
BROKEN=$(find "$ROOT/ihp-sg13cmos5l" -xtype l 2>/dev/null | wc -l)
echo "  broken links in sg13cmos5l: $BROKEN"

echo
echo "=== the file the LVS deck needs ==="
ls -la "$ROOT/ihp-sg13cmos5l/libs.tech/klayout/tech/lvs/rule_decks/sram_integration.lvs" 2>&1
readlink -f "$ROOT/ihp-sg13cmos5l/libs.tech/klayout/tech/lvs/rule_decks/sram_integration.lvs" 2>&1

echo
if [ "$BROKEN" -eq 0 ]; then
  echo "OK: every link in the sg13cmos5l tree resolves"
else
  echo "STILL BROKEN: $BROKEN links"
  find "$ROOT/ihp-sg13cmos5l" -xtype l 2>/dev/null | head -5
fi
