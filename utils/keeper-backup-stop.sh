#!/usr/bin/env bash
set -euo pipefail

# Stop every node of a ClickHouseKeeperInstallation for velero's volume
# snapshots, or start them again.
#
# Usage: keeper-backup-stop.sh <on|off> <namespace> <chk>
#
# Keeper always stops fully: its nodes' volumes aren't snapshotted atomically
# together, and stopping it is also what holds ClickHouse's replicated tables
# still (see clickhouse-backup-stop.sh).
#
# This scales the StatefulSets itself rather than setting spec.stop. Coming back
# from spec.stop, the operator starts one node at a time and waits for it, but
# one node of three has no quorum, so it never becomes ready.

action="$1"
namespace="$2"
chk="$3"

STOP_TIMEOUT="${STOP_TIMEOUT:-10m}"
START_TIMEOUT="${START_TIMEOUT:-30m}"

selector="clickhouse-keeper.altinity.com/chk=$chk"

suspend() {
  kubectl -n "$namespace" patch clickhousekeeperinstallation "$chk" --type=merge -p "{\"spec\":{\"suspend\":\"$1\"}}"
}

scale_all() {
  local sts statefulsets
  statefulsets=$(kubectl -n "$namespace" get statefulset -l "$selector" -o jsonpath='{.items[*].metadata.name}')
  [ -n "$statefulsets" ] || { echo "No StatefulSets found for $namespace/$chk." >&2; return 1; }
  for sts in $statefulsets; do # one per node
    kubectl -n "$namespace" scale statefulset "$sts" --replicas="$1"
  done
}

case "$action" in
  on)
    suspend yes
    scale_all 0
    kubectl -n "$namespace" wait pod -l "$selector" --for=delete --timeout "$STOP_TIMEOUT"
    ;;
  off)
    if [ "$(kubectl -n "$namespace" get clickhousekeeperinstallation "$chk" -o jsonpath='{.spec.suspend}')" != "yes" ]; then
      echo "$namespace/$chk isn't suspended; nothing to resume."
      exit 0
    fi
    scale_all 1
    kubectl -n "$namespace" wait pod -l "$selector" --for=create --timeout "$START_TIMEOUT"
    kubectl -n "$namespace" wait pod -l "$selector" --for=condition=Ready --timeout "$START_TIMEOUT"
    suspend no
    ;;
  *)
    echo "Usage: $0 <on|off> <namespace> <chk>" >&2
    exit 2
    ;;
esac
