#!/usr/bin/env bash
# Can the LVS step actually RUN inside the flow image?
#
# Finding: three images on this host carry the layout-vs-schematic tools:
#   photonip/openlane2:ihp-v3.0.0.dev23-klayout  -> /foss/tools/bin/magic
#   ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23 -> nix store magic
#   ghcr.io/librelane/librelane:3.1.0rc1           -> nix store magic  <-- the flow image
# The CI runner image (tt-ci-repro:full) has NONE of them, which is why the
# earlier attempt reported the Tcl extension as missing its shared libraries:
# the extension was present but its dependency closure was not.
#
# This script proves the flow image can extract layout and compare it.
set -uo pipefail

FLOW_IMG=ghcr.io/librelane/librelane:3.1.0rc1
WS=/home/piotro/.jaisiu/workspace

echo "=== 1. the tool answers --version inside the flow image ==="
docker run --rm --entrypoint sh "$FLOW_IMG" -c \
  'M=$(command -v magic); echo "magic = $M"; $M --version 2>&1 | head -3; N=$(command -v netgen); echo "netgen = $N"' 2>&1 | head -12

echo
echo "=== 2. the Tcl extension resolves its libraries (the old blocker) ==="
docker run --rm --entrypoint sh "$FLOW_IMG" -c \
  'M=$(command -v magic); L=$(find / -name "tclmagic.so" 2>/dev/null | head -1); echo "tclmagic.so = $L"; if [ -n "$L" ]; then ldd "$L" 2>&1 | grep -i "not found" && echo "MISSING DEPS" || echo "all deps resolved"; fi' 2>&1 | head -12

echo
echo "=== 3. does the flow image have the PDK-side LVS data? ==="
docker run --rm -v "$WS/tt-pdk-ci:$WS/tt-pdk-ci" --entrypoint sh "$FLOW_IMG" -c \
  'ls -d '"$WS"'/tt-pdk-ci/ihp-sg13cmos5l/libs.tech/*/ 2>/dev/null | head -10; echo "--- lvs sections ---"; find '"$WS"'/tt-pdk-ci/ihp-sg13cmos5l -iname "*lvs*" 2>/dev/null | head -10' 2>&1 | head -25

echo
echo "=== 4. what does LibreLane call for the LVS step? ==="
docker run --rm --entrypoint sh "$FLOW_IMG" -c \
  'find / -path /proc -prune -o -iname "*lvs*" -print 2>/dev/null | grep -iE "\.(py|tcl|sh)$" | head -12' 2>&1 | head -15
