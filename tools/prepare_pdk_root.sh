#!/usr/bin/env bash
# Prepare a LibreLane-compatible PDK root for the CI reproduction.
#
# The IHP PDK on this host ships libs.tech/librelane/ (the LibreLane
# layout). Some flow packages look for libs.tech/openlane/ instead, so
# the TOOLCHAIN doc records adding an openlane -> librelane symlink.
# We build a prepared copy so the original PDK tree is never modified.
set -euo pipefail

SRC="${SRC:-/home/node/.jaisiu/workspace/tt-pdk-root/ihp-sg13cmos5l}"
DST_ROOT="${DST_ROOT:-/home/node/.jaisiu/workspace/tt-pdk-ci}"

mkdir -p "$DST_ROOT"
rm -rf "$DST_ROOT/ihp-sg13cmos5l"
cp -a "$SRC" "$DST_ROOT/ihp-sg13cmos5l"

LTS="$DST_ROOT/ihp-sg13cmos5l/libs.tech"
for alt in openlane; do
  if [ -d "$LTS/librelane" ] && [ ! -e "$LTS/$alt" ]; then
    ln -sfn librelane "$LTS/$alt"
    echo "linked libs.tech/$alt -> librelane"
  fi
done

echo "prepared PDK root at $DST_ROOT"
ls -la "$LTS" | head -20
