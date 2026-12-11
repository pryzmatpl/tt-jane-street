#!/usr/bin/env bash
# Does the Tcl extension of the layout tool actually resolve its libraries?
#
# The previous probe reported "MISSING DEPS", but that verdict came from
# `ldd`, which is not present in the image -- the shell fell through to the
# echo branch. So the verdict was an artifact of the probe, not a real
# finding. This one asks the dynamic loader itself.
set -uo pipefail

FLOW_IMG=ghcr.io/librelane/librelane:3.1.0rc1

echo "=== loader view of the Tcl extension ==="
docker run --rm --entrypoint sh "$FLOW_IMG" -c \
  'L=$(find /nix/store -name "tclmagic.so" 2>/dev/null | head -1); echo "lib = $L"; /nix/store/*/bin/*ldd "$L" 2>/dev/null || python3 - <<PY
import ctypes, os
p = "$L"
try:
    ctypes.CDLL(p)
    print("LOADS: the dynamic loader resolved every dependency")
except OSError as e:
    print("LOAD FAILED:", e)
PY' 2>&1 | head -12

echo
echo "=== does the tool actually start and read a PDK tech file? ==="
docker run --rm -v /home/piotro/.jaisiu/workspace/tt-pdk-ci:/pdk --entrypoint sh "$FLOW_IMG" -c \
  'M=$(command -v magic); printf "quit\n" > /tmp/in.magic; $M -dnull -noconsole -rcfile /dev/null /tmp/in.magic 2>&1 | head -8; echo "rc=$?"; echo "--- the PDK magic tech file ---"; ls /pdk/ihp-sg13cmos5l/libs.tech/magic/ | head' 2>&1 | head -20

echo
echo "=== and can it load the IHP tech? ==="
docker run --rm -v /home/piotro/.jaisiu/workspace/tt-pdk-ci:/pdk --entrypoint sh "$FLOW_IMG" -c \
  'cd /tmp; T=$(ls /pdk/ihp-sg13cmos5l/libs.tech/magic/*.tcl 2>/dev/null | head -1); echo "tech file = $T"; if [ -n "$T" ]; then printf "tech load %s\nquit\n" "$T" > /tmp/t.magic; $(command -v magic) -dnull -noconsole -rcfile /dev/null /tmp/t.magic 2>&1 | head -12; fi' 2>&1 | head -20
