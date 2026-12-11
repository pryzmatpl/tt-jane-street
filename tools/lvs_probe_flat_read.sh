#!/usr/bin/env bash
# Can the reader take the FLATTENED schematic?
#
# The reader's limitation, proven minimally: within one circuit it applies
# the FIRST call's arity to every other call. Two empty hand-written
# subcircuits of different widths are enough to show it, and so is one
# cell called twice with different widths.
#
# The way out that does not change the comparison: write the schematic
# FLAT. Every library cell is expanded into the transistor body the PDK's
# CDL carries, and every line in it is a DEVICE line rather than a
# subcircuit call. Devices are not calls, so the arity rule does not
# apply to them -- and the device-level netlist is what the comparison is
# actually about, since the layout's extracted netlist is device-level
# too.
#
# The cost is size: 21,828 cells expand to about 109,000 device lines.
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
echo "  lines: $(wc -l < "$D/flat.spice" 2>/dev/null)"
echo "  the first lines:"
head -4 "$D/flat.spice" 2>&1 | cut -c1-100

echo
echo "=== can the reader read it? ==="
# The whole output, not a grep of it: a silent reader and a reader that
# crashed look the same from a grep.
#
# The memory matters: the first attempt was killed (exit 137) on a flat
# schematic of 109,743 device lines. The reader materialises the whole
# netlist, so the container needs room for it.
timeout 2400 docker run --rm \
  --memory 24g \
  -w /work/.lvsprobe \
  -v "$HOST_STAGE:/work" \
  -v "$HOST_PDK:/pdk:ro" \
  --entrypoint klayout \
  ghcr.io/librelane/librelane:3.1.0rc1 \
  -b -r probe.lvs \
  -rd "schematic=/work/.lvsprobe/flat.spice" 2>&1 | tail -20
echo "exit: ${PIPESTATUS[0]}"
