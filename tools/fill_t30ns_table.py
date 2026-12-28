#!/usr/bin/env python3
"""Fill the 30 ns measurement table in docs/flow-rerun-30ns.md.

Reads the measured metrics.json (the flow's own output) and rewrites the
table between the BEGIN/END markers, verbatim. Refuses to write if the
metrics file is missing, so the table can never claim a value that was
not measured.

Usage:
    python3 tools/fill_t30ns_table.py <metrics.json> [resolved.json] [sdc_file]
"""
import json
import os
import sys

DOC = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                   "docs", "flow-rerun-30ns.md")
BEGIN = "<!-- MEASUREMENT-TABLE-30NS:BEGIN -->"
END = "<!-- MEASUREMENT-TABLE-30NS:END -->"


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    mpath = sys.argv[1]
    rpath = sys.argv[2] if len(sys.argv) > 2 else None
    sdc = sys.argv[3] if len(sys.argv) > 3 else None
    # Optional 4th argument: the run's START timestamp, as an ISO-8601
    # UTC string. The metrics file's mtime is the run's COMPLETION time;
    # the start time lives only in the doc, so it is passed in rather
    # than lost when this script rewrites the table block.
    run_start = sys.argv[4] if len(sys.argv) > 4 else None

    if not os.path.exists(mpath):
        print(f"REFUSING: metrics file not found: {mpath}")
        return 1
    m = json.load(open(mpath))

    res = {}
    if rpath and os.path.exists(rpath):
        try:
            res = json.load(open(rpath))
        except Exception:
            res = {}

    def g(k):
        v = m.get(k)
        return str(v) if v is not None else "<ABSENT>"

    # Exact gate keys, per the plan's acceptance criteria.
    setup_key = "timing__setup_vio__count__corner:nom_slow_1p08V_125C"
    hold_keys = sorted(k for k in m if k.startswith("timing__hold_vio__count"))
    drc_keys = sorted(k for k in m
                      if k.startswith("route__drc_errors") and "__iter" not in k)
    antenna_keys = sorted(k for k in m if "antenna" in k.lower())
    disc_keys = sorted(k for k in m if "disconnected" in k.lower())

    rows = []

    rows.append(("setup violations (slow corner)", setup_key, g(setup_key)))
    for k in hold_keys:
        rows.append((f"hold violations — `{k}`", k, g(k)))
    for k in drc_keys:
        rows.append((f"route DRC errors — `{k}`", k, g(k)))
    for k in antenna_keys:
        rows.append((f"antenna — `{k}`", k, g(k)))
    for k in disc_keys:
        rows.append((f"disconnected pins — `{k}`", k, g(k)))
    rows.append(("utilisation (stdcell)", "design__instance__utilization",
                 g("design__instance__utilization")))
    rows.append(("instance area", "design__instance__area", g("design__instance__area")))
    rows.append(("die area", "design__die__area", g("design__die__area")))
    rows.append(("die bbox", "design__die__bbox", g("design__die__bbox")))
    rows.append(("instance count", "design__instance__count", g("design__instance__count")))
    rows.append(("worst setup slack (slow)", "timing__setup__ws__corner:nom_slow_1p08V_125C",
                 g("timing__setup__ws__corner:nom_slow_1p08V_125C")))
    rows.append(("setup TNS (slow)", "timing__setup__tns__corner:nom_slow_1p08V_125C",
                 g("timing__setup__tns__corner:nom_slow_1p08V_125C")))
    rows.append(("fmax (slow)", "timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk",
                 g("timing__clock__fmax__corner:nom_slow_1p08V_125C__clock:clk")))
    rows.append(("max slew violations (slow)",
                 "design__max_slew_violation__count__corner:nom_slow_1p08V_125C",
                 g("design__max_slew_violation__count__corner:nom_slow_1p08V_125C")))
    rows.append(("max cap violations (slow)",
                 "design__max_cap_violation__count__corner:nom_slow_1p08V_125C",
                 g("design__max_cap_violation__count__corner:nom_slow_1p08V_125C")))
    rows.append(("max fanout violations (slow)",
                 "design__max_fanout_violation__count__corner:nom_slow_1p08V_125C",
                 g("design__max_fanout_violation__count__corner:nom_slow_1p08V_125C")))
    rows.append(("power grid violations", "design__power_grid_violation__count",
                 g("design__power_grid_violation__count")))
    rows.append(("worst IR drop", "ir__drop__worst", g("ir__drop__worst")))
    rows.append(("clock period (resolved.json)", "CLOCK_PERIOD",
                 str(res.get("CLOCK_PERIOD", "<ABSENT>"))))
    if run_start:
        rows.append(("run start (UTC)", "run start", run_start))

    # Timestamps: the metrics file's own mtime is the run's completion time.
    import datetime
    mtime = datetime.datetime.fromtimestamp(
        os.path.getmtime(mpath), datetime.timezone.utc
    ).strftime("%Y-%m-%d %H:%M:%S UTC")
    rows.append(("metrics file written (run completion)", "mtime", mtime))

    if sdc and os.path.exists(sdc):
        cc = ""
        for line in open(sdc):
            if "create_clock" in line:
                cc = line.strip()
                break
        rows.append(("SDC create_clock", "sdc", cc or "<not found>"))

    setup_count = m.get(setup_key)
    if setup_count == 0:
        verdict = ("GATE CLOSED — the measured setup violation count is "
                   "exactly `0`.")
    elif setup_count is None:
        verdict = "not_run — the key is absent from the metrics file."
    else:
        verdict = (f"GATE OPEN — the measured setup violation count is "
                   f"`{setup_count}`, not 0.")

    out = [BEGIN, "", f"*Clock period: {res.get('CLOCK_PERIOD', '<ABSENT>')} ns. "
           f"Verbatim from the flow's own output.*", "",
           "| metric | key in `runs/wokwi/final/metrics.json` | measured value |",
           "|---|---|---|"]
    for label, key, val in rows:
        out.append(f"| {label} | `{key}` | **{val}** |")
    out += ["", f"**Setup gate verdict: {verdict}**", "", END]

    doc = open(DOC).read()
    if BEGIN not in doc or END not in doc:
        print("REFUSING: markers not found in the doc")
        return 1
    pre = doc.split(BEGIN)[0]
    post = doc.split(END)[1]

    # The prose gate status is derived from the measurement too, so the
    # document cannot read "not_run" while the table holds a number, nor
    # read "closed" without the count being exactly 0.
    pre = pre.replace(
        "The run has not yet produced\n`runs/wokwi/final/metrics.json`; this "
        "section is filled from that file,\nverbatim, when the run finishes.",
        "Every value below is read verbatim from the run's own\n"
        "`runs/wokwi/final/metrics.json`.")

    # The gate sentences live on BOTH sides of the markers: the status
    # banner before the table, the closing statement after it. Patch both.
    def patch_gate(text):
        if setup_count == 0:
            text = text.replace(
                "**Gate status: `not_run`.**",
                "**Gate status: CLOSED -- the measured setup violation count "
                "is exactly `0`.**")
            text = text.replace(
                "**The setup gate is closed only if the measured\n"
                "`timing__setup_vio__count__corner:nom_slow_1p08V_125C` is "
                "exactly `0`.**",
                "**The setup gate IS closed: the measured count is exactly "
                "`0`.**\n"
                "`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = `0`.")
            text = text.replace(
                "Until that file exists, the gate is `not_run` -- not closed, "
                "not failed.",
                "The gate is closed.")
            text = text.replace(
                "Until that file exists, the gate is `not_run` \u2014 not closed, "
                "not failed.",
                "The gate is closed.")
        elif setup_count is not None:
            text = text.replace(
                "**Gate status: `not_run`.**",
                f"**Gate status: OPEN -- the measured setup violation count is "
                f"`{setup_count}`, not 0.**")
            text = text.replace(
                "**The setup gate is closed only if the measured\n"
                "`timing__setup_vio__count__corner:nom_slow_1p08V_125C` is "
                "exactly `0`.**",
                f"**The setup gate is NOT closed: the measured count is "
                f"`{setup_count}`, not 0.**\n"
                f"`timing__setup_vio__count__corner:nom_slow_1p08V_125C` = "
                f"`{setup_count}`.")
            text = text.replace(
                "Until that file exists, the gate is `not_run` -- not closed, "
                "not failed.",
                "The gate is open.")
            text = text.replace(
                "Until that file exists, the gate is `not_run` \u2014 not closed, "
                "not failed.",
                "The gate is open.")
        return text

    pre = patch_gate(pre)
    post = patch_gate(post)

    open(DOC, "w").write(pre + "\n".join(out) + post)
    print(f"table filled from {mpath}")
    print(verdict)
    return 0


if __name__ == "__main__":
    sys.exit(main())
