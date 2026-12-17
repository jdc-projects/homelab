#!/usr/bin/env bash
set -euo pipefail

# Make a ClickHouseInstallation safe for velero's volume snapshots, or resume it.
#
# Usage: clickhouse-backup-stop.sh <on|off> <namespace> <chi>
#
# "on" leaves ClickHouse running whenever it can. MergeTree parts are immutable
# and appear by atomic rename, so a live ZFS snapshot of one volume recovers
# like a power cut. Run it AFTER the ClickHouseKeeperInstallations are stopped:
#   - no Keeper: nothing to stop
#   - Keeper stopped: replicated tables are read-only, so no replica can move
#     ahead of Keeper's state. Reads and non-replicated tables keep working
#   - Keeper still answering (e.g. not in this cluster, or not backed up): its
#     state and the replicas' would be from different moments, so stop fully
#   - an instance with several volumes, or Keeper embedded in a ClickHouse with
#     several volumes: those aren't snapshotted atomically together, stop fully

action="$1"
namespace="$2"
chi="$3"

STOP_TIMEOUT="${STOP_TIMEOUT:-10m}"
START_TIMEOUT="${START_TIMEOUT:-30m}"
MAX_KEEPERS=15

selector="clickhouse.altinity.com/chi=$chi"

in_clickhouse() {
  kubectl -n "$namespace" exec "$1" -c clickhouse -- "${@:2}"
}

# Reads the running server's merged config, so it sees Keeper however it was
# configured: the CHI itself, a template, or a custom config file.
config_key() {
  in_clickhouse "$1" clickhouse extract-from-config --try \
    --config-file /var/lib/clickhouse/preprocessed_configs/config.xml --key "$2"
}

# Prints why ClickHouse can't stay up, or nothing if it can.
blocker() {
  local pods pod volumes total=0 embedded="" section i host port
  pods=$(kubectl -n "$namespace" get pod -l "$selector" -o jsonpath='{.items[*].metadata.name}')
  [ -n "$pods" ] || { echo "no running pods to check"; return; }

  for pod in $pods; do
    volumes=$(kubectl -n "$namespace" get pod "$pod" -o yaml |
      yq '[.spec.volumes[] | select(has("persistentVolumeClaim"))] | length')
    [ "$volumes" -le 1 ] || { echo "$pod has $volumes volumes"; return; }
    total=$((total + volumes))

    [ -z "$(config_key "$pod" keeper_server.tcp_port)$(config_key "$pod" keeper_server.tcp_port_secure)" ] || embedded="$pod"

    for section in zookeeper keeper; do
      for ((i = 0; i < MAX_KEEPERS; i++)); do
        host=$(config_key "$pod" "$section.node[$i].host")
        [ -n "$host" ] || break
        case "$host" in localhost | 127.0.0.1 | ::1) continue ;; esac
        port=$(config_key "$pod" "$section.node[$i].port")
        # shellcheck disable=SC2016 # expanded by the pod's shell
        if in_clickhouse "$pod" timeout 5 bash -c '</dev/tcp/$0/$1' "$host" "${port:-2181}" 2>/dev/null; then
          echo "Keeper $host still answers"
          return
        fi
      done
    done
  done

  [ -z "$embedded" ] || [ "$total" -le 1 ] || echo "$embedded embeds Keeper and the installation has $total volumes"
}

case "$action" in
  on)
    # Outside the test below, so that a failed check stops the script.
    reason=$(blocker)
    if [ -z "$reason" ]; then
      echo "$namespace/$chi can be snapshotted live; leaving it running."
      exit 0
    fi
    echo "Stopping $namespace/$chi: $reason."
    kubectl -n "$namespace" patch clickhouseinstallation "$chi" --type=merge -p '{"spec":{"stop":"1"}}'
    # Not .status.status: it can still say Completed from before the patch.
    kubectl -n "$namespace" wait pod -l "$selector" --for=delete --timeout "$STOP_TIMEOUT"
    ;;
  off)
    if [ "$(kubectl -n "$namespace" get clickhouseinstallation "$chi" -o jsonpath='{.spec.stop}')" != "1" ]; then
      echo "$namespace/$chi isn't stopped; nothing to resume."
      exit 0
    fi
    kubectl -n "$namespace" patch clickhouseinstallation "$chi" --type=merge -p '{"spec":{"stop":"0"}}'
    # Pods first, for the same reason.
    kubectl -n "$namespace" wait pod -l "$selector" --for=create --timeout "$START_TIMEOUT"
    kubectl -n "$namespace" wait clickhouseinstallation "$chi" --timeout "$START_TIMEOUT" --for "jsonpath={.status.status}=Completed"
    kubectl -n "$namespace" wait pod -l "$selector" --for=condition=Ready --timeout "$START_TIMEOUT"
    ;;
  *)
    echo "Usage: $0 <on|off> <namespace> <chi>" >&2
    exit 2
    ;;
esac
