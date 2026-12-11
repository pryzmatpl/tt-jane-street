#!/usr/bin/env bash
# Which line of the schematic makes the reader stop?
#
# The isolated calls all read. The full schematic does not. So something
# BEFORE the failing line puts the reader into a state where the call at
# line 12 no longer matches.
#
# The reader processes a file top to bottom. A `.subckt` that is still open
# when a call appears, or a definition that appears AFTER its first use,
# both change what the reader knows at a given line.
#
# So the schematic is bisected: the first N instances are kept, and the
# first failing N is reported. Binary search over the instance count.
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci
HOST_STAGE="${HOST_STAGE:-/home/piotro/.jaisiu/workspace/tt-jane-street-lvs}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

D="$STAGE/.lvsprobe"
mkdir -p "$D"
SRC="$STAGE/tt_um_jane_street.spice"

cat > "$D/probe.lvs" <<'LVS'
reader = RBA::NetlistSpiceReader.new
schematic($schematic, reader)
puts "PROBE: read ok"
LVS

# The head of the file, up to and including the .subckt line.
head -n 7 "$SRC" > "$D/head.txt"

# Build a schematic with the first N instance lines.
build() {
  local n="$1" out="$2"
  cat "$D/head.txt" > "$out"
  grep -E "^X" "$SRC" | head -n "$n" >> "$out"
  echo ".ends tt_um_jane_street" >> "$out"
}

try() {
  local n="$1"
  build "$n" "$D/t.spice"
  docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/t.spice" 2>&1 | grep -aE "PROBE|ERROR" | head -3
}

TOTAL=$(grep -cE "^X" "$SRC")
echo "total instance lines: $TOTAL"
echo
echo "=== first 20 ==="
try 20
echo
echo "=== first 200 ==="
try 200
echo
echo "=== first 2000 ==="
try 2000
echo
echo "=== all ==="
try "$TOTAL"
