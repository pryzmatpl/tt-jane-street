#!/usr/bin/env bash
# Put the ordinary build tools on PATH.
#
# The flow image is a nix image: it has iverilog and verilator and the
# EDA stack, but it does not have make, sed or grep on PATH. The
# gate-level cocotb test needs all three -- the Makefile.sim is run
# with make, the source list is extracted with sed, and the Makefile
# itself uses grep.
#
# They are in the nix store, and found by GLOB because a nix store path
# is a hash that changes whenever the image's nixpkgs pin moves.
set -uo pipefail

added=0
for pattern in /nix/store/*-coreutils-*/bin /nix/store/*-gnumake-*/bin; do
  for dir in $pattern; do
    if [ -d "$dir" ]; then
      export PATH="$dir:$PATH"
      added=$((added + 1))
    fi
  done
done

echo "SETUP: added $added tool directories to PATH"
for t in make sed grep gawk diff cmp; do
  printf "SETUP: %-6s " "$t"
  command -v "$t" || echo "ABSENT"
done

# The PATH has to survive into the image's later RUN steps, and ENV
# cannot run a shell substitution -- so it is written into a profile
# file that those steps source.
mkdir -p /etc/profile.d
{
  echo "export PATH=$PATH"
} > /etc/profile.d/tt-tools.sh
chmod +x /etc/profile.d/tt-tools.sh
if [ -f /root/.bashrc ]; then
  echo ". /etc/profile.d/tt-tools.sh" >> /root/.bashrc
fi
echo "SETUP: wrote /etc/profile.d/tt-tools.sh"

# make and sed are the two the cocotb run needs. Fail here, with a
# readable message, rather than three layers deeper.
for t in make sed; do
  if ! command -v "$t" >/dev/null 2>&1; then
    echo "SETUP: $t is missing and the gate-level test cannot run" >&2
    exit 1
  fi
done

echo "SETUP: ok"
