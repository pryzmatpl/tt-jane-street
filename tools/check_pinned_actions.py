"""Check that every action in every workflow is pinned to a commit SHA.

WHY THIS EXISTS

The Tiny Tapeout action is versioned by a TAG, and the tag MOVED. On
2026-12-23 `ttihp27a` was repointed from the commit that produced every
artefact measured in docs/ to one that installs LibreLane 3.1.0 instead
of 3.1.0rc1 -- and tt-support-tools' `main` moved with it, changing the
precheck's rules.

Nothing in the repository said so. The CI just quietly ran a different
toolchain, and a design that had passed locally produced a different
answer. A tag is a name; a name can be moved.

So every `uses:` of a third-party action has to name a commit SHA, and
a tag is only allowed where it is a version of something that is not
expected to move.

WHAT IS ALLOWED

  * a 40-character hex SHA -- always fine;
  * a tag -- fine for actions whose tags are immutable by policy
    (actions/checkout@v7, actions/setup-python@v7), because those are
    the GitHub-maintained actions and their tags are version numbers,
    not moving targets;
  * `main` / `master` -- NOT fine, never.

The rule is deliberately simple so that it can be checked without
network access and without a YAML parser.

Usage:
    python3 tools/check_pinned_actions.py
"""
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
WORKFLOWS = os.path.join(ROOT, ".github", "workflows")

# GitHub's own actions, whose tags are version numbers rather than
# moving targets. Their tags are also not something this repository
# controls.
GITHUB_OWNED = ("actions/",)

SHA_RE = re.compile(r"^[0-9a-f]{40}$")
USES_RE = re.compile(r"^\s*uses:\s*(\S+)\s*(#.*)?$")

# A tag that names a version: v7, v2.6, v3.1.0rc1, ...
VERSION_TAG_RE = re.compile(r"^v\d")


def main():
    problems = []
    checked = 0

    for name in sorted(os.listdir(WORKFLOWS)):
        if not name.endswith((".yaml", ".yml")):
            continue
        path = os.path.join(WORKFLOWS, name)
        with open(path) as fh:
            for lineno, line in enumerate(fh, 1):
                m = USES_RE.match(line)
                if not m:
                    continue
                ref = m.group(1).strip("'\"")
                if ref.startswith("./") or ref.startswith("docker://"):
                    continue  # a local action
                checked += 1

                if "@" not in ref:
                    problems.append(
                        f"{name}:{lineno}  {ref}  -- no ref at all")
                    continue

                action, _, ref = ref.partition("@")

                if SHA_RE.match(ref):
                    continue  # pinned to a commit: always fine

                if action.startswith(GITHUB_OWNED) and VERSION_TAG_RE.match(ref):
                    continue  # a GitHub-maintained action's version tag

                problems.append(
                    f"{name}:{lineno}  {action}@{ref}  -- not a commit SHA")

    print(f"checked {checked} action uses across {WORKFLOWS}")
    if problems:
        print()
        print("FAIL  these actions are not pinned to a commit SHA:")
        for p in problems:
            print(f"  {p}")
        print()
        print("      A tag can be MOVED. The ttihp27a tag was moved on")
        print("      2026-12-23, which silently changed the toolchain under")
        print("      this repository and changed the precheck's rules.")
        return 1

    # The tt-support-tools checkout has to be the SAME COMMIT everywhere.
    #
    # It is not a formality. The gds job, the precheck, the gl_test and
    # the viewer all read the same checkout, and the precheck's RULES
    # come from it. If the gds job used one commit and the precheck
    # used another, the design would be built with one set of rules
    # and checked with another -- and the check would be about a
    # design that was never built.
    refs = set()
    for name in sorted(os.listdir(WORKFLOWS)):
        if not name.endswith((".yaml", ".yml")):
            continue
        with open(os.path.join(WORKFLOWS, name)) as fh:
            for lineno, line in enumerate(fh, 1):
                m = re.search(r"tools-ref:\s*'?([^'\s]+)'?", line)
                if m:
                    refs.add(m.group(1))

    if len(refs) > 1:
        print()
        print("FAIL  the workflows disagree about which tt-support-tools to use:")
        for r in sorted(refs):
            print(f"  {r}")
        return 1
    if refs:
        ref = next(iter(refs))
        if not SHA_RE.match(ref):
            print()
            print(f"FAIL  tt-support-tools is pinned to {ref!r}, not a commit SHA")
            return 1
        print(f"PASS  every workflow uses the same tt-support-tools commit")

    print("PASS  every third-party action is pinned to a commit SHA")
    return 0


if __name__ == "__main__":
    sys.exit(main())
