#!/usr/bin/env python3
"""Print the directory that holds cocotb's Makefile.sim.

The path moved between cocotb versions and there is no supported way to
ask for it:

    cocotb 1.x   <site-packages>/cocotb/share/makefiles
    cocotb 2.x   <site-packages>/cocotb_tools/share/makefiles

Hardcoding either one makes the Makefile work on exactly one version.
The CI installs from `cocotb>=1.8`, which resolves to 2.x today, so a
hardcoded 1.x path fails there with

    No rule to make target '.../cocotb/share/makefiles/Makefile.sim'

-- an error that looks like a missing file in the checkout rather than
a version difference.

This tries both, and fails loudly if neither is there, so the failure
names the real problem.
"""
import os
import sys


def candidates():
    seen = []
    for mod in ("cocotb_tools", "cocotb"):
        try:
            m = __import__(mod)
        except ImportError:
            continue
        root = os.path.dirname(os.path.abspath(m.__file__))
        seen.append(os.path.join(root, "share", "makefiles"))
        # Some distributions put the share tree beside the package.
        seen.append(os.path.join(os.path.dirname(root), "share", "makefiles"))
    return seen


def main():
    tried = candidates()
    for path in tried:
        if os.path.isfile(os.path.join(path, "Makefile.sim")):
            print(path)
            return 0
    sys.stderr.write("cocotb's Makefile.sim was not found. Tried:\n")
    for path in tried:
        sys.stderr.write(f"  {path}\n")
    sys.stderr.write("\nIs cocotb installed?  pip install -r test/requirements.txt\n")
    return 1


if __name__ == "__main__":
    sys.exit(main())
