#!/usr/bin/env bash
# Does the precheck image's layout tool actually run?
#
# The precheck shells out to it by name, so "the binary is on PATH" is
# not enough -- it has to RUN, which means its shared libraries have
# to resolve too. The binary is copied out of the flow image, so it
# brings its own expectations about the dynamic loader.
set -uo pipefail

IMAGE="${IMAGE:-tt-precheck:local}"

docker run --rm --entrypoint bash "$IMAGE" -lc '
echo "=== is it there? ==="
ls -la /usr/local/bin/klayout 2>&1
command -v klayout || echo "not on PATH"
echo
echo "=== does it RUN? ==="
klayout -v 2>&1 | head -5
echo "rc=$?"
echo
echo "=== what is missing? ==="
ldd /usr/local/bin/klayout 2>&1 | grep -i "not found" | head -10
echo
echo "=== the library path ==="
echo "LD_LIBRARY_PATH=$LD_LIBRARY_PATH"
ls /opt/klayout-lib 2>&1 | head -5
'
