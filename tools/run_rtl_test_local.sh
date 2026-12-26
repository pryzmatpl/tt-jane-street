#!/usr/bin/env bash
# Run the RTL testbench, the way the CI's `make` does.
#
# The CI's test job runs:
#
#   cd test
#   make clean
#   make TOOLS_REF=../tt-support-tools PDK_ROOT=/home/runner/pdk
#   python -m cocotb_tools.check_results results.xml
#
# and `make` includes test-rtl, which compiles and runs the Verilog
# testbench. That testbench has to compile too: the cocotb testbench
# and it are different files, and one of them compiling says nothing
# about the other.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"

docker run --rm -v "$REPO:/work" -w /work --entrypoint bash \
  ghcr.io/librelane/librelane:3.1.0rc1 -lc '
    cd /work
    echo "=== compiling the RTL testbench ==="
    if ! iverilog -g2012 -o /tmp/tb.vvp \
            src/project.sv src/pio.sv test/tb_jane_street.v 2>&1 \
            | grep -v "sorry:" | grep -v "^$"; then
        :
    fi
    if [ ! -f /tmp/tb.vvp ]; then
        echo "FAIL  the RTL testbench did not compile"
        exit 1
    fi
    echo
    echo "=== running it ==="
    vvp /tmp/tb.vvp 2>&1 | tail -30
  '
