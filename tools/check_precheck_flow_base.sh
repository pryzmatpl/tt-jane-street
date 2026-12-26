#!/usr/bin/env bash
# Can the FLOW image be the precheck image's base?
#
# The flow image has the klayout BINARY and the klayout Python module
# and magic-vlsi. It does NOT have yowasp-yosys, which the precheck's
# Verilog syntax check needs.
#
# The question is whether pip can supply yowasp-yosys into it. The
# flow image's Python is a nix environment with a read-only
# site-packages, so the install has to go to a --target directory and
# be put on PYTHONPATH -- and the yowasp-yosys ENTRY POINT has to end
# up on PATH.
#
# If this works, the precheck image is the flow image plus pip, which
# is much simpler than copying binaries and libraries between images.
set -uo pipefail

IMAGE="${IMAGE:-ghcr.io/librelane/librelane:3.1.0rc1}"

docker run --rm --entrypoint bash "$IMAGE" -lc '
set -uo pipefail

echo "=== what the flow image has ==="
printf "%-14s " klayout; command -v klayout || echo ABSENT
printf "%-14s " magic; command -v magic || echo ABSENT
printf "%-14s " yowasp-yosys; command -v yowasp-yosys || echo ABSENT
python3 -c "import klayout; print(\"the klayout module\", klayout.__version__)" 2>&1|tail -1

echo
echo "=== can pip supply yowasp-yosys and gdstk? ==="
python3 -c "import urllib.request; urllib.request.urlretrieve(\"https://bootstrap.pypa.io/get-pip.py\", \"/tmp/get-pip.py\")" \
    && python3 /tmp/get-pip.py --target /opt/pip >/dev/null 2>&1 \
    && PYTHONPATH=/opt/pip python3 -m pip install --no-cache-dir --target /opt/precheck-python yowasp-yosys gdstk 2>&1 | tail -3

echo
echo "=== what did we get? ==="
ls /opt/precheck-python/bin 2>/dev/null | head -5
PYTHONPATH=/opt/precheck-python python3 -c "import gdstk; print(\"gdstk\", gdstk.__version__)" 2>&1|tail -1
'
