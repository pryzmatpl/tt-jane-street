"""Check a cocotb results.xml and fail if anything failed.

cocotb ships `cocotb_tools.check_results`, but only from version 2
onwards. The CI installs cocotb from pip with `cocotb>=1.8`, which
resolves to 2.x today, so the workflow's own
`python -m cocotb_tools.check_results results.xml` works there. The
Makefile cannot rely on it: this repository also has to build on a
machine with cocotb 1.9, where the module does not exist and the
import fails with a ModuleNotFoundError that looks like a broken test
rather than a missing optional helper.

So this reads the XML itself. The file is a JUnit-style report: every
testcase carries a <failure> or <error> child when it did not pass.
"""
import sys
import xml.etree.ElementTree as ET


def main(path):
    try:
        tree = ET.parse(path)
    except FileNotFoundError:
        print(f"FAIL  no results file at {path}")
        print("      the cocotb test did not run, or it died before "
              "writing its report")
        return 1
    except ET.ParseError as exc:
        print(f"FAIL  {path} is not valid XML: {exc}")
        return 1

    root = tree.getroot()
    cases = root.iter("testcase")

    total = failed = errored = skipped = 0
    problems = []
    for case in cases:
        total += 1
        name = case.get("name", "?")
        if case.find("failure") is not None:
            failed += 1
            problems.append((name, "failure", case.find("failure")))
        elif case.find("error") is not None:
            errored += 1
            problems.append((name, "error", case.find("error")))
        elif case.find("skipped") is not None:
            skipped += 1

    print(f"cocotb: {total} tests, {failed} failed, {errored} errored, "
          f"{skipped} skipped")

    if problems:
        print()
        for name, kind, node in problems:
            msg = (node.get("message") or "").strip()
            print(f"  {kind.upper()}  {name}")
            if msg:
                for line in msg.splitlines()[:12]:
                    print(f"          {line}")
        print()
        print(f"FAIL  {failed + errored} of {total} cocotb tests did not pass")
        return 1

    if total == 0:
        print("FAIL  the results file contains no tests")
        return 1

    print("PASS  all cocotb tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else "results.xml"))
