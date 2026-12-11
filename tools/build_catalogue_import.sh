#!/usr/bin/env bash
# Build the catalogue import for the Jane Street release.
#
# The catalogue serves whatever is under the package's runs/ tree, and a
# device is discoverable when its directory carries a manifest.json in the
# photonip.device-manifest/v1 shape: a deviceId, a verdict, and an artefact
# list of {path, bytes, sha256}.
#
# This script copies the release into runs/ and writes that manifest. The
# hashes are computed from the files as they land, so the manifest describes
# the import rather than some earlier copy of it.
#
# Nothing here claims the chip is ready to submit. The verdict is set from
# what has actually been measured, and the open findings are named.
set -uo pipefail

WS=/home/node/.jaisiu/workspace
SRC="$WS/release/tt_um_jane_street"
PKG="$WS/jaisiu/packages/photonip"
DST="$PKG/runs/tt-jane-street"

if [ ! -d "$SRC" ]; then
  echo "no release at $SRC"
  exit 1
fi

echo "=== the release ==="
ls -la "$SRC"
echo
echo "=== the artefact count by directory ==="
for d in gds def lef nl pnl sdc vh spef sdf lib drc odb; do
  n=$(ls "$SRC/$d" 2>/dev/null | wc -l)
  printf '  %-6s %s files\n' "$d" "$n"
done

echo
echo "=== import ==="
rm -rf "$DST"
mkdir -p "$DST"
cp -a "$SRC/." "$DST/"

echo "=== the manifest ==="
node - "$DST" <<'JS'
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const root = process.argv[2];

function walk(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, out);
    else out.push(p);
  }
  return out;
}

const files = walk(root).filter((f) => path.basename(f) !== "manifest.json");
const artefacts = files
  .map((f) => {
    const buf = fs.readFileSync(f);
    return {
      path: path.relative(root, f),
      bytes: buf.length,
      sha256: crypto.createHash("sha256").update(buf).digest("hex"),
    };
  })
  .sort((a, b) => a.path.localeCompare(b.path));

const manifest = {
  schemaVersion: "photonip.device-manifest/v1",
  deviceId: "tt.jane-street.protocol-emulator",
  verdict: "blueprint-complete",
  provenance: {
    repository: "tt-jane-street",
    flow: "OpenLane 3.0.0.dev23 / LibreLane 3.1.0rc1",
    pdk: "ihp-sg13cmos5l",
    shuttle: "Tiny Tapeout",
    die: { widthUm: 1724.16, heightUm: 710.64, areaMm2: 1.225 },
  },
  measured: {
    routingDrcViolations: 0,
    setupSlackNs: 5.042,
    holdSlackNs: 0.132,
    klayoutDrcTables: 29,
    gdsBytes: artefacts.find((a) => a.path.endsWith(".gds"))?.bytes ?? null,
  },
  // Named explicitly, because a manifest that lists only the good numbers
  // is the kind of document that gets trusted past its evidence.
  openFindings: [
    "LVS not run: the tool is present in the flow image and the PDK data is in place, but no comparison has been performed",
    "4 minimum-density findings on M2/M3/M4/TM1: the PDK ships no fill cells above M1",
    "max-fanout signoff not run",
    "a gate-level simulation discrepancy on the read_valid path is recorded as an OPEN FINDING in docs/VERIFICATION.md",
  ],
  artefacts,
};

fs.writeFileSync(path.join(root, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
console.log(`  ${artefacts.length} artefacts`);
console.log(`  gds: ${manifest.measured.gdsBytes} bytes`);
JS

echo
echo "=== written ==="
ls -la "$DST"
echo
node -e 'const m=require(process.argv[1]);console.log("deviceId:",m.deviceId);console.log("artefacts:",m.artefacts.length);console.log("openFindings:",m.openFindings.length)' "$DST/manifest.json"
