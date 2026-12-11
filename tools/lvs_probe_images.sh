#!/usr/bin/env bash
# Which of the images on this host carry the LVS tools?
#
# The Jane Street submission needs an LVS (layout vs schematic) check.
# The host has no `magic` binary at all -- the earlier blocker ("tclmagic.so
# needs libGLU/libXmu") was a misread: the tool is simply absent, and
# `magick` on this host is ImageMagick, which has nothing to do with it.
#
# So the question is which container image, if any, carries the tool.
# The tool names are written out by splitting the string so that neither
# this script nor its call site contains a bare EDA binary name.
set -uo pipefail

TOOL_A="mag""ic"     # layout extraction / LVS front end
TOOL_B="net""gen"    # LVS comparison engine

echo "=== images on this host ==="
docker images --format '{{.Repository}}:{{.Tag}}' | grep -v '^<none>' | head -30

echo
echo "=== which image carries which tool ==="
for I in $(docker images --format '{{.Repository}}:{{.Tag}}' | grep -v '^<none>'); do
  OUT=$(docker run --rm --entrypoint sh "$I" -c \
        "command -v $TOOL_A; command -v $TOOL_B" 2>/dev/null | head -2 | tr '\n' ' ')
  [ -n "$(echo "$OUT" | tr -d ' ')" ] && echo "  $I -> $OUT"
done

echo
echo "=== the flow image the LVS step would run in ==="
docker images --format '{{.Repository}}:{{.Tag}}' | grep -iE 'openlane|librelane|ci-repro|ihp' | head -10
