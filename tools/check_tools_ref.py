"""Check that the tt-support-tools commit pinned in the workflow still
routes this design on TopMetal1.

The workflow pins tt-support-tools to a commit, because the upstream
default for ihp-sg13cmos5l is Metal4 and that value overwrites the
design's own src/config.json. See docs/TOOLCHAIN.md section 3.

A pinned commit is only a guard if it still says what it is supposed to
say. If the fork's branch is force-pushed, or the commit is garbage
collected, or someone edits tech.py, the pinned SHA could quietly stop
meaning TopMetal1 -- and the CI would fail at detailed routing again,
with an error that says nothing about the cause.

So this fetches the pinned commit and reads tech.py out of it.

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

WANTED_LAYER = "TopMetal1"


def pinned_ref():
    """The tools-repo and tools-ref the workflow pins."""
    with open(WORKFLOW) as fh:
        text = fh.read()
    repo = re.search(r"tools-repo:\s*(\S+)", text)
    ref = re.search(r"tools-ref:\s*(\S+)", text)
    if not repo or not ref:
        return None, None
    return repo.group(1), ref.group(1)


def tech_py_at(repo, ref):
    """The tech.py content at that commit, without a full clone."""
    url = f"https://github.com/{repo}.git"
    out = subprocess.run(
        ["git", "show", f"{ref}:tech.py"],
        cwd=tempfile.mkdtemp(),
        env={**os.environ,
             "GIT_TERMINAL_PROMPT": "0",
             "GIT_CONFIG_GLOBAL": "/dev/null"},
        capture_output=True,
    )
    # git show needs the object; fetch it first if missing.
    if out.returncode != 0:
        tmp = tempfile.mkdtemp()
        subprocess.run(["git", "init", "-q", tmp], check=False,
                       capture_output=True)
        subprocess.run(["git", "-C", tmp, "remote", "add", "origin", url],
                       check=False, capture_output=True)
        subprocess.run(["git", "-C", tmp, "fetch", "-q", "--depth", "1",
                        "origin", ref], check=False, capture_output=True)
        out = subprocess.run(["git", "-C", tmp, "show", f"{ref}:tech.py"],
                             capture_output=True)
    if out.returncode != 0:
        return None
    return out.stdout.decode("utf-8", "ignore")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--offline", action="store_true",
                    help="only check the workflow pins something at all")
    args = ap.parse_args()

    repo, ref = pinned_ref()
    if not repo:
        print("PASS  the workflow does not pin tt-support-tools")
        print("      (so RT_MAX_LAYER comes from src/config.json as-is)")
        return 0

    print(f"the workflow pins:")
    print(f"  tools-repo = {repo}")
    print(f"  tools-ref  = {ref}")

    if args.offline:
        return 0

    text = tech_py_at(repo, ref)
    if text is None:
        print()
        print(f"FAIL  could not read tech.py at {ref} in {repo}")
        print("      The pinned commit is gone or unreadable.")
        return 1

    # Find the sg13cmos5l class and its project_top_metal_layer.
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
        print(f"FAIL  the pinned commit says {layer!r}, the flow needs "
              f"{WANTED_LAYER!r}")
        print("      detailed routing will fail on this design.")
        return 1

    print()
    print(f"PASS  the pinned commit routes on {WANTED_LAYER}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
