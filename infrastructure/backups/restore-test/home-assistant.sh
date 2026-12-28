#!/usr/bin/env bash
# Restore drill for Home Assistant (see home-assistant.yaml). Run from anywhere:
#
#   infrastructure/backups/restore-test/home-assistant.sh
#
# Asks for the backup encryption key (Home Assistant: Settings > System >
# Backups > Settings, or your emergency kit), restores the newest B2 backup, and
# serves it on http://localhost:8124 until you press Ctrl+C. Everything it
# created is deleted on exit. The real Home Assistant is never contacted.
set -euo pipefail

ns=ha-restore-test
port=8124 # not 8123, so it can't be mistaken for the real one
here=$(cd "$(dirname "$0")" && pwd)
k() { kubectl --context "$context" "$@"; }

context=$(kubectl config current-context)
k get cronjob restic-b2 -n backups >/dev/null || {
  echo "Context '$context' is not the homelab cluster. Switch with: kubectl config use-context <name>" >&2
  exit 1
}
if k get namespace "$ns" >/dev/null 2>&1; then
  echo "A drill is already there. Delete it first: kubectl delete namespace $ns" >&2
  exit 1
fi

read -rsp "Backup encryption key (not shown; just press Enter if backups are unencrypted): " key
echo

cleanup() {
  echo
  echo "Deleting the drill..."
  k delete namespace "$ns" --ignore-not-found
}
trap cleanup EXIT
trap 'exit 130' INT TERM

k apply -f "$here/home-assistant.yaml"
# Secrets go through pipes: never printed, on a command line or on disk
printf %s "$key" | k create secret generic ha-backup-key -n "$ns" --from-file=key=/dev/stdin
unset key
k get secret restic-b2 -n backups -o go-template='{"apiVersion":"v1","kind":"Secret","metadata":{"name":"restic-b2"},"data":{{"{"}}{{$c := ""}}{{range $n, $v := .data}}{{$c}}"{{$n}}":"{{$v}}"{{$c = ","}}{{end}}{{"}"}}}' |
  k create -n "$ns" -f -

for step in fetch-backup restore cut-network; do
  echo "== $step"
  until state=$(k get pod home-assistant -n "$ns" -o jsonpath="{.status.initContainerStatuses[?(@.name=='$step')].state}") &&
    [[ $state == *running* || $state == *terminated* ]]; do
    sleep 2
  done
  k logs -f -n "$ns" home-assistant -c "$step"
  until code=$(k get pod home-assistant -n "$ns" -o jsonpath="{.status.initContainerStatuses[?(@.name=='$step')].state.terminated.exitCode}") &&
    [[ -n $code ]]; do
    sleep 1
  done
  if [[ $code != 0 ]]; then
    echo "Step '$step' failed (exit code $code)." >&2
    exit 1
  fi
done

echo "== starting Home Assistant"
k wait pod/home-assistant -n "$ns" --for=condition=Ready --timeout=5m
for _ in $(seq 60); do
  k exec -n "$ns" home-assistant -c home-assistant -- curl -skfo /dev/null http://127.0.0.1:8123/manifest.json 2>/dev/null && break
  sleep 5
done

echo
echo "Open http://localhost:$port and log in with your usual Home Assistant account."
echo "Expected: dashboards and automations are there, devices are unavailable (no network)."
echo "Press Ctrl+C when done; that deletes the drill."
k port-forward -n "$ns" pod/home-assistant "$port:8123"
