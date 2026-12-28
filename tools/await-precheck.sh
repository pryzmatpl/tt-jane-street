#!/usr/bin/env bash
# Wait for the precheck container to exit and record its verdict.
#
# The precheck's DRC over a 59 MB GDS takes over an hour, so it runs
# detached and this waits for the verdict. The verdict is the competition's
# bar -- "a passing GDS and precheck" -- measured on the artefact that
# would actually be submitted.
set -uo pipefail

OUT=/tmp/precheck-25ns-verdict.txt
LOG=/tmp/precheck-25ns-full.log

echo "waiting for the precheck container to exit..." | tee "$OUT"
while true; do
  state="$(docker inspect -f '{{.State.Status}}' precheck-25ns 2>/dev/null || echo gone)"
  case "$state" in
    exited|gone)
      break
      ;;
  esac
  sleep 30
done

docker logs precheck-25ns > "$LOG" 2>&1

{
  echo "=== the precheck verdict on the 25 ns artefacts ==="
  echo "container finished: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo
  echo "=== the artefact under test ==="
  sha256sum "$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/gds/tt_um_jane_street.gds"
  sha256sum "$HOME/.jaisiu/flow-reruns/t25ns/runs/wokwi/final/lef/tt_um_jane_street.lef"
  echo
  echo "=== every check line, verbatim ==="
  grep -E "^(INFO|WARNING|ERROR)|error|violation|passed|PRECHECK_RC|total error" "$LOG" \
    | grep -viE "Memory Usage" | tail -60
  echo
  echo "=== the last 40 lines, verbatim ==="
  tail -40 "$LOG"
  echo
  echo "=== THE VERDICT ==="
  if grep -q "PRECHECK_RC=0" "$LOG"; then
    echo "PASS: the precheck returned PRECHECK_RC=0"
  else
    echo "NOT PASSED: no PRECHECK_RC=0 in the log"
  fi
} >> "$OUT" 2>&1

echo "done -> $OUT"
