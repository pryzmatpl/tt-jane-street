"""Check the routing layer tt-support-tools will use for this PDK.

On ihp-sg13cmos5l, TopMetal1 is reserved for the chip-level power grid
that runs over all the tiles. A project must route on Metal1-Metal4
only, and the precheck rejects TopMetal1 shapes:

    # tt-support-tools precheck/tech_data.py
    # and minus TopMetal1, which is reserved for the chip-level power grid.
    valid_layers_ihp_sg13cmos5l = [... "Metal4.pin" ... "TopMetal1.nofill" ...]

tt-support-tools therefore sets project_top_metal_layer = "Metal4" for
this PDK. That is deliberate: it is the override that stops a design
opting into TopMetal1.

The mistake this guards against is a real one. A local OpenROAD run
with -top_routing_layer TopMetal1 DOES converge -- it produced a GDS
with 40504 -> 0 routing violations -- so it looks like the fix. It is
not: the artefact fails the precheck, and the five routing layers are
not available to the design.

So this reads tech.py from upstream tt-support-tools and fails if the
routing layer is anything other than Metal4.

Usage:
    python3 tools/check_tools_ref.py [--offline]
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
WORKFLOW = os.path.join(ROOT, ".github", "workflows", "gds.yaml")

# TopMetal1 is the chip-level power grid on this PDK. Not available.
WANTED_LAYER = "Metal4"


def _unquote(value: str) -> str:
    """Strip the YAML quoting from a scalar.

    The workflow pins the repository and the ref as quoted strings, and a
    naive regex captures the quotes with them -- which then builds the
    URL 'https://github.com/'TinyTapeout/tt-support-tools'.git' and fails
    to fetch. That failure looks like "could not read tech.py from
    tt-support-tools", which reads as a network problem rather than a
    parsing bug.
    """
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        return value[1:-1]
    return value


def upstream_tools_ref():
    """The tt-support-tools repo/ref the GDS workflow uses."""
    with open(WORKFLOW) as fh:
        text = fh.read()
    repo = re.search(r"tools-repo:\s*(\S+)", text)
    ref = re.search(r"tools-ref:\s*(\S+)", text)
    if repo:
        return _unquote(repo.group(1)), (_unquote(ref.group(1)) if ref else None)
    # Not pinned: the action's default.
    return "TinyTapeout/tt-support-tools", None


def tech_py_at(repo, ref):
    """The tech.py content at that ref, without a full clone."""
    tmp = tempfile.mkdtemp()
    url = f"https://github.com/{repo}.git"

    def git(*args, **kw):
        return subprocess.run(["git", "-C", tmp, *args],
                              capture_output=True, **kw)

    git("init", "-q")
    git("remote", "add", "origin", url)
    if ref:
        git("fetch", "-q", "--depth", "1", "origin", ref)
    else:
        git("fetch", "-q", "--depth", "1", "origin", "HEAD")
    out = git("show", "FETCH_HEAD:tech.py")
    if out.returncode != 0:
        return None
    return out.stdout.decode("utf-8", "ignore")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--offline", action="store_true",
                    help="only report what the workflow pins")
    args = ap.parse_args()

    repo, ref = upstream_tools_ref()
    print(f"the GDS workflow uses tt-support-tools:")
    print(f"  repo = {repo}")
    print(f"  ref  = {ref or '(default HEAD)'}")

    if args.offline:
        return 0

    text = tech_py_at(repo, ref)
    if text is None:
        print()
        print("FAIL  could not read tech.py from tt-support-tools")
        return 1

    m = re.search(r"class\s+IHPCmos5lTech.*?project_top_metal_layer\s*=\s*\"([^\"]+)\"",
                  text, re.S)
    if not m:
        print()
        print("FAIL  no project_top_metal_layer found for IHPCmos5lTech")
        return 1

    layer = m.group(1)
    print()
    print(f"  IHPCmos5lTech.project_top_metal_layer = {layer!r}")

    if layer != WANTED_LAYER:
        print()
        print(f"FAIL  the routing layer is {layer!r}, it must be "
              f"{WANTED_LAYER!r}")
        print("      On ihp-sg13cmos5l TopMetal1 is reserved for the "
              "chip-level power grid and the precheck rejects it.")
        return 1

    print()
    print(f"PASS  the design routes on {WANTED_LAYER}, and TopMetal1 is "
          "left to the power grid")
    return 0


if __name__ == "__main__":
    sys.exit(main())
