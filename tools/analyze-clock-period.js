// Analysis of the slow-corner setup violators -> the clock period that closes them.
//
// Source of truth: runs/wokwi/57-openroad-stapostpnr/nom_slow_1p08V_125C/violator_list.rpt
// Every entry is a register-to-register setup path, so for a clock period P the
// slack of a path is slack(17) + (P - 17): the arrival time and the required
// time both scale with the period and the difference is linear.
//
// Run: node tools/analyze-clock-period.js
import fs from "node:fs";
import path from "node:path";

const RPT = process.argv[2]
  ? path.resolve(process.argv[2])
  : "runs/wokwi/57-openroad-stapostpnr/nom_slow_1p08V_125C/violator_list.rpt";

if (!fs.existsSync(RPT)) {
  console.error(`no violator list at ${RPT}`);
  process.exit(1);
}

const lines = fs
  .readFileSync(RPT, "utf8")
  .split("\n")
  .filter((l) => l.includes("[setup"));

const entries = lines
  .map((l) => {
    const slack = parseFloat(l.split(":").pop());
    const m = l.match(/\[setup[^\]]*\]\s*(\S+)\s*->\s*(\S+)/);
    return { slack, from: m?.[1] ?? "?", to: m?.[2] ?? "?" };
  })
  .filter((e) => !Number.isNaN(e.slack));

const PERIOD_17 = 17;
const worst = Math.min(...entries.map((e) => e.slack));
const minPeriod = PERIOD_17 - worst;

console.log(`violators parsed      : ${entries.length}`);
console.log(`worst slack at 17 ns : ${worst.toFixed(4)} ns`);
console.log(`minimum period       : ${minPeriod.toFixed(4)} ns  (${(1000 / minPeriod).toFixed(2)} MHz)`);

console.log("\n--- how many violators remain, by period ---");
for (const p of [22, 22.5, 23, 24, 25, 26, 28, 30]) {
  const remaining = entries.filter((e) => e.slack + (p - PERIOD_17) < 0).length;
  const w = (worst + (p - PERIOD_17)).toFixed(3);
  console.log(
    `  ${String(p).padStart(4)} ns (${(1000 / p).toFixed(1).padStart(5)} MHz) -> ` +
      `${String(remaining).padStart(3)} violators, worst slack ${w} ns`,
  );
}

console.log("\n--- the startpoints that carry the violations ---");
const byStart = new Map();
for (const e of entries) {
  const cur = byStart.get(e.from) ?? { n: 0, worst: Infinity };
  byStart.set(e.from, { n: cur.n + 1, worst: Math.min(cur.worst, e.slack) });
}
for (const [sp, v] of [...byStart].sort((a, b) => b[1].n - a[1].n)) {
  console.log(`  ${sp.padEnd(12)} ${String(v.n).padStart(3)} violators, worst ${v.worst.toFixed(4)} ns`);
}

console.log("\n--- the slack distribution ---");
for (const t of [5.5, 4.5, 3.5, 2.5, 1.5, 0.5]) {
  console.log(`  slack < -${t} ns : ${entries.filter((e) => e.slack < -t).length}`);
}

console.log(
  "\nNOT CLAIMED: that a re-run at this period closes the gate. The resizer" +
    "\nrepairs toward the constraint it is given, so the buffer counts and the" +
    "\nnet lengths change with the period. This is the arithmetic of the CURRENT" +
    "\nrouted design; the gate is closed by a MEASURED re-run.",
);
