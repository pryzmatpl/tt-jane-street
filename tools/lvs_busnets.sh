#!/usr/bin/env bash
# The failing call, in isolation, with the CDL included.
#
# Every cell reads fine ALONE, and every call in the real schematic has
# exactly the pin count the CDL declares. Yet the real schematic fails at
# one call with "4 expected, got 5".
#
# So the difference between the per-cell probe and the real file is not the
# cell and not the pin count. It is the NETS: the per-cell probe used the
# CDL's pin NAMES as net names, and the real file uses the design's net
# names -- some of which are bus nets like `uo_out[4]`.
#
# A SPICE reader treats `[...]` as its own bus syntax, and a bus net can
# expand into several nets. That is how a five-pin call comes to expect
# four: the reader sees fewer tokens than the declaration.
#
# So: the same call, with plain net names and with bus net names.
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

# 1: plain net names.
cat > "$D/plain.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
X1 sg13cmos5l_and2_2 out1 in1 in2 VDD VSS
.ends top
EOF

# 2: the same, with a bus net name.
cat > "$D/bus.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
X1 sg13cmos5l_and2_2 \uo_out[4] net21630 \read_shift[0] VDD VSS
.ends top
EOF

# 3: a bus net name, NOT escaped.
cat > "$D/busraw.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
X1 sg13cmos5l_and2_2 uo_out[4] net21630 read_shift[0] VDD VSS
.ends top
EOF

# 4: bus net names, but the cell is one whose CDL name ends in _1.
cat > "$D/bus1.spice" <<'EOF'
.include "/pdk/ihp-sg13cmos5l/libs.ref/sg13cmos5l_stdcell/cdl/sg13cmos5l_stdcell.cdl"
.subckt top
X1 sg13cmos5l_and2_1 engine_we net6485 net1 VDD VSS
.ends top
EOF

for F in plain bus busraw bus1; do
  echo "=== $F.spice ==="
  docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/$F.spice" 2>&1 | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+" | head -3
done
