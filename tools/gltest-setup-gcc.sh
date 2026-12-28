#!/usr/bin/env bash
# Put a working C compiler on PATH, for cocotb's VPI module build.
#
# The flow image is a nix image with no apt and no gcc on PATH. The
# compiler is in the nix store, and it is found by GLOB because a nix
# store path is a hash that changes whenever the image's nixpkgs pin
# moves.
#
# The WRAPPER is what is wanted, not the bare gcc: the wrapper sets up
# the include and library paths, and the bare gcc does not know where
# its own headers are. The wrapper also calls `as` and `ld` by name, so
# its own bin directory has to be on PATH too -- that is the part that
# makes the bare invocation fail with a confusing error.
set -uo pipefail

GCC_BIN=""
for pattern in /nix/store/*-gcc-wrapper-*/bin /nix/store/*-gcc-[0-9]*/bin; do
  for candidate in $pattern; do
    if [ -x "$candidate/gcc" ]; then
      GCC_BIN="$candidate"
      break
    fi
  done
  [ -n "$GCC_BIN" ] && break
done

if [ -z "$GCC_BIN" ]; then
  echo "SETUP: no gcc found in the nix store" >&2
  ls -d /nix/store/*gcc* 2>/dev/null | head -20 >&2
  exit 1
fi

echo "SETUP: gcc from $GCC_BIN"
export PATH="$GCC_BIN:$PATH"

# A wrapper on PATH under a name that is already on it, so that
# everything the build calls finds the nix one.
cat > /usr/local/bin/gcc <<EOF
#!/usr/bin/env bash
export PATH="$GCC_BIN:\$PATH"
exec "$GCC_BIN/gcc" "\$@"
EOF
chmod +x /usr/local/bin/gcc

cat > /usr/local/bin/g++ <<EOF
#!/usr/bin/env bash
export PATH="$GCC_BIN:\$PATH"
exec "$GCC_BIN/g++" "\$@"
EOF
chmod +x /usr/local/bin/g++

echo "SETUP: gcc --version"
gcc --version | head -1
echo "SETUP: as"
command -v as
echo "SETUP: ok"
