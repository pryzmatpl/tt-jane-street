#!/usr/bin/env bash
# What does the copied layout-tool binary need to run?
#
# "cannot execute: required file not found" from the dynamic loader
# means the binary's INTERPRETER is missing -- the ELF's PT_INTERP
# entry, which on Linux is the C runtime's loader. The binary itself
# is present; what it names is not.
#
# The flow image is nix-based, so its loader lives in the nix store
# under a hash, and the copy does not carry it.
set -uo pipefail

IMAGE="${IMAGE:-tt-precheck:local}"

docker run --rm --entrypoint bash "$IMAGE" -lc '
echo "=== the ELF header ==="
head -c 64 /usr/local/bin/klayout | od -c | head -5

echo
echo "=== the interpreter it names ==="
python3 - <<'"'"'PYEOF'"'"'
import struct
with open("/usr/local/bin/klayout", "rb") as f:
    data = f.read()
# e_phoff, e_phentsize, e_phnum
e_phoff = struct.unpack_from("<Q", data, 0x20)[0]
e_phentsize = struct.unpack_from("<H", data, 0x36)[0]
e_phnum = struct.unpack_from("<H", data, 0x38)[0]
for i in range(e_phnum):
    off = e_phoff + i * e_phentsize
    p_type, p_flags = struct.unpack_from("<II", data, off)
    p_offset, p_vaddr = struct.unpack_from("<QQ", data, off + 0x08)
    p_filesz, = struct.unpack_from("<Q", data, off + 0x20)
    if p_type == 3:  # PT_INTERP
        print("  PT_INTERP:", data[p_offset:p_offset + p_filesz].rstrip(b"\x00").decode())
PYEOF

echo
echo "=== is the loader there? ==="
ls -la /lib64/ld-linux-x86-64.so.2 2>&1 | head -2

echo
echo "=== the flow image has one -- where? ==="
echo "(the flow image is nix-based, so it is under a hashed path)"
'
