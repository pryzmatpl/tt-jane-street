#!/usr/bin/env bash
# What does the LVS reader actually see?
#
# The deck reports "Pin count mismatch between circuit definition and circuit
# call: 4 expected, got 5". The CDL declares sg13cmos5l_or2_2 with FIVE pins
# (X A B VDD VSS) and the call has five, so either the include is not being
# read, or the reader has a definition of its own somewhere.
#
# This asks the question INSIDE the deck's own DSL, because the DSL's
# `schematic()` is what does the reading, and a plain script cannot
# reproduce what it does. The deck is the PDK's own, with one line added
# at the top that reports the reader's view before the comparison starts.
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci

# The daemon resolves a bind-mount source on ITS OWN host, where the
# workspace lives at a different path than it does in the gateway.
HOST_STAGE="${HOST_STAGE:-/home/piotro/.jaisiu/workspace/tt-jane-street-lvs}"
HOST_PDK="${HOST_PDK:-/home/piotro/.jaisiu/workspace/tt-pdk-ci}"

mkdir -p "$STAGE/.inspect"

# The probe deck: the PDK's own deck, with the reader's view reported
# immediately after the schematic is read and before anything else runs.
cat > "$STAGE/.inspect/probe_deck.lvs" <<'LVS'
# The PDK's own reader, so the probe sees what the comparison sees.
reader = RBA::NetlistSpiceReader.new

if $schematic
  schematic($schematic, reader)
  logger.info("PROBE: schematic read ok")
  sch = RBA::Netlist.new
  sch.read($schematic)
  logger.info("PROBE: circuits = #{sch.each_circuit.count}")
  sch.each_circuit do |c|
    next unless c.name =~ /or2_2|inv_1|and2_1/
    logger.info("PROBE: #{c.name} has #{c.pin_count} pins")
  end
else
  logger.info("PROBE: no schematic given")
end
LVS

echo "=== the reader's view of the schematic ==="
docker run --rm \
  -w /work \
  -v "$HOST_STAGE:/work" \
  -v "$HOST_PDK:/pdk:ro" \
  --entrypoint klayout \
  ghcr.io/librelane/librelane:3.1.0rc1 \
  -b -r .inspect/probe_deck.lvs \
  -rd "schematic=/work/tt_um_jane_street.spice" \
  -rd "input=/work/gds/tt_um_jane_street.gds" \
  -rd "topcell=tt_um_jane_street" 2>&1 | grep -aE "PROBE|ERROR|error" | head -20
