#!/usr/bin/env bash
# Wait for the precheck verdict and print it.
set -uo pipefail
SSH="ssh -F /dev/null -i /home/node/.ssh/jaisiu_host_ed25519 \
  -o IdentitiesOnly=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/home/node/.ssh/known_hosts -o BatchMode=yes \
  -o ConnectTimeout=10 piotro@172.17.0.1"

for _ in $(seq 1 60); do
  out="$($SSH 'cat /tmp/precheck-25ns-verdict.txt 2>/dev/null' 2>/dev/null)"
  case "$out" in
    *"THE VERDICT"*)
      printf '%s\n' "$out"
      exit 0
      ;;
  esac
  sleep 30
done
echo "still running; current state:"
$SSH 'docker ps -a --filter name=precheck-25ns --format "{{.Status}}"; docker logs precheck-25ns 2>&1 | grep -viE "Memory Usage" | tail -12'
