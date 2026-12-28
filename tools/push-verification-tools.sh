#!/usr/bin/env bash
# Commit the verification tooling (precheck runner, gate-level image).
set -uo pipefail
cd "$HOME/.jaisiu/workspace/tt-jane-street" || exit 1

git add \
  tools/run_precheck_25ns.sh \
  tools/await-precheck.sh \
  tools/fetch-precheck-verdict.sh \
  tools/run-gl-test-25ns.sh \
  tools/Dockerfile.gltest \
  tools/gltest-setup-gcc.sh \
  tools/gltest-setup-tools.sh \
  tools/probe-simulators.sh \
  test/gate_level_netlist.v

git -c user.name="Jaisiu" -c user.email="agents@pryzm.at" commit -m "feat(tools): run the precheck and the gate-level test on the shipped artefact

Two gates of the competition's own bar have never run on this
repository, because both CI jobs sit behind 'needs: gds' and the gds
job is cancelled at GitHub Actions' 6-hour wall.

  * tools/run_precheck_25ns.sh runs the Tiny Tapeout precheck over the
    25 ns GDS and LEF -- the artefact that would actually be submitted
    -- with the precheck's own entry point, in the precheck's own
    container, staging the DEF template one level above the working
    directory and BOTH PDKs so the DRC deck's symlink into ihp-sg13g2
    resolves.

  * tools/run-gl-test-25ns.sh runs the gate-level cocotb test against
    the shipped netlist, copying it over test/gate_level_netlist.v
    exactly as the CI job does.

The gate-level image is a plain ubuntu:24.04 rather than the flow
image. The flow image has iverilog but is a nix image -- no make, no
sed on PATH, no apt, and a read-only site-packages that pip cannot
install cocotb into. The openlane2 image has the same shape. A plain
ubuntu has all of it.

Co-Authored-By: Jaisiu <agents@pryzm.at>" || echo "(nothing to commit)"

git push origin master:main
echo
git ls-remote origin HEAD
