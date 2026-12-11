#!/usr/bin/env bash
# Can the container read the staged directory at all?
#
# The KLayout probe reported "Unable to open file:
# /work/.inspect/inspect_reader.rb" for a file that EXISTS in the mounted
# directory. Either the mount is not what the probe thinks, or the
# container's user cannot read it.
set -uo pipefail

STAGE=/home/node/.jaisiu/workspace/tt-jane-street-lvs
PDK=/home/node/.jaisiu/workspace/tt-pdk-ci

docker run --rm -w /work -v "$STAGE:/work" -v "$PDK:/pdk:ro" --entrypoint sh \
  ghcr.io/librelane/librelane:3.1.0rc1 \
  -c 'id; echo "--- ls /work ---"; ls -la /work/.inspect/ 2>&1 | head -5; echo "--- stat ---"; stat -c "%A %U %n" /work/.inspect/inspect_reader.rb 2>&1; echo "--- read test ---"; head -2 /work/.inspect/inspect_reader.rb 2>&1; echo "--- the pdk ---"; ls /pdk/ihp-sg13cmos5l/libs.ref/ 2>&1 | head -4' 2>&1 | tail -20
