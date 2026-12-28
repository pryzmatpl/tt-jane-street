#!/usr/bin/env bash
# Run the assembler tests on the host (the container has no pytest).
set -uo pipefail
cd "$HOME/.jaisiu/workspace/tt-jane-street" || exit 1
python3 -m pytest test/test_jas.py -q 2>&1 | tail -40
