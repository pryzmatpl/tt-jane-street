#!/usr/bin/env bash
# Does the reader accept the FLATTENED schematic?
#
# The reader's limitation, proven minimally: within one circuit it takes
# the FIRST call's arity and applies it to every other call. Two empty
# hand-written subcircuits of different widths are enough to show it.
#
# So the schematic is written FLAT: every library cell is expanded into
# the transistor body the PDK's CDL carries, and every line in it is a
# DEVICE line rather than a subcircuit call. Devices are not calls, so
# the arity rule does not apply to them.
#
# The design has 21,828 logic instances; the expanded schematic is large
# (about 14 MB), so the read is given time.
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci
HOST_STAGE="${HOST_STAGE:-/home/piotro/.jaisiu/workspace/tt-jane-street-lvs}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

D="$STAGE/.lvsprobe"
mkdir -p "$D"

cat > "$D/probe.lvs" <<'LVS'
reader = RBA::NetlistSpiceReader.new
schematic($schematic, reader)
puts "PROBE: read ok"
LVS

echo "=== the flattened schematic ==="
ls -la "$D/flat.spice" 2>&1
head -3 "$D/flat.spice" 2>&1
echo "..."
tail -2 "$D/flat.spice" 2>&1

echo
echo "=== can the reader read it? ==="
timeout 1800 docker run --rm \
  -w /work/.lvsprobe \
  -v "$HOST_STAGE:/work" \
  -v "$HOST_PDK:/pdk:ro" \
  --entrypoint klayout \
  ghcr.io/librelane/librelane:3.1.0rc1 \
  -b -r probe.lvs \
  -rd "schematic=/work/.lvsprobe/flat.spice" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+|error[^\"]*" | head -5
