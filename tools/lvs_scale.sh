#!/usr/bin/env bash
# Which call does the reader object to?
#
# The reader reads a short file and rejects a long one, and every cell
# reads fine alone. So the count is swept with the file built EXACTLY as
# the writer emits it -- the head up to and including the .subckt, then
# the calls, then .ends.
#
# The first failing count is the answer, and the call at that count is the
# one the reader disagrees with.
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

python3 - "$SRC" "$D/head.txt" <<'PY'
import sys
src, out = sys.argv[1], sys.argv[2]
head = []
for line in open(src, errors="replace").read().splitlines():
    head.append(line)
    if line.startswith(".subckt"):
        break
open(out, "w").write("\n".join(head) + "\n")
PY

try() {
  local n="$1"
  {
    cat "$D/head.txt"
    grep -E "^X" "$SRC" | head -n "$n"
    echo ".ends tt_um_jane_street"
  } > "$D/t.spice"
  docker run --rm \
    -w /work/.lvsprobe \
    -v "$HOST_STAGE:/work" \
    -v "$HOST_PDK:/pdk:ro" \
    --entrypoint klayout \
    ghcr.io/librelane/librelane:3.1.0rc1 \
    -b -r probe.lvs \
    -rd "schematic=/work/.lvsprobe/t.spice" 2>&1 \
    | grep -aoE "PROBE: read ok|[0-9]+ expected, got [0-9]+" | head -1
}

echo "=== a sweep ==="
for N in 3 4 5 6 7 8 10 20 50 100; do
  R=$(try "$N")
  printf "  %5d calls: %s\n" "$N" "${R:-<no output>}"
  case "$R" in
    "PROBE: read ok") ;;
    *) echo "  -> first failure at $N calls"; break ;;
  esac
done
