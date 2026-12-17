#!/usr/bin/env bash
set -euo pipefail

# Quiesce a CNPG cluster for velero's volume snapshots, or resume it.
#
# Usage: postgres-backup-fence.sh <on|off> <namespace> <cluster>
#
# "on" fences (stops postgres on) every replica and leaves the primary serving.
# The primary's volume is then snapshotted live: one volume is one atomic ZFS
# snapshot, which postgres recovers from like a power cut. Replicas must stop
# BEFORE any snapshot is taken, so that each can only be behind the primary's
# snapshot, never ahead of it; after a restore they catch up by streaming.
#   - any number of replicas: all are fenced
#   - no replicas: nothing to fence, the lone instance is snapshotted live
#   - separate WAL volume or tablespaces: an instance then spans volumes that
#     aren't snapshotted atomically together, so ALL instances are fenced,
#     primary included (the database is down until "off")
#
# https://cloudnative-pg.io/documentation/current/fencing/

action="$1"
namespace="$2"
cluster="$3"

STOP_TIMEOUT="${STOP_TIMEOUT:-600}" # seconds, for all instances together
START_TIMEOUT="${START_TIMEOUT:-30m}"

get_cluster() {
  kubectl -n "$namespace" get clusters.postgresql.cnpg.io "$cluster" -o yaml
}

# True once postgres can no longer write to the instance's volume. A missing pod
# or stopped container counts: the fence keeps postgres down if it comes back.
is_stopped() {
  local running
  running=$(kubectl -n "$namespace" get pod "$1" --ignore-not-found \
    -o jsonpath='{.status.containerStatuses[?(@.name=="postgres")].state.running.startedAt}')
  [ -n "$running" ] || return 0
  # The postmaster removes its pid file as the last step of shutting down.
  [ "$(kubectl -n "$namespace" exec "$1" -c postgres -- \
    sh -c 'test -e "$PGDATA/postmaster.pid" && echo up || echo down')" = "down" ]
}

case "$action" in
  on)
    spec=$(get_cluster)
    primary=$(yq '.status.currentPrimary // ""' <<< "$spec")
    target=$(yq '.status.targetPrimary // ""' <<< "$spec")
    if [ -z "$primary" ] || [ "$primary" != "$target" ]; then
      echo "$namespace/$cluster has no settled primary (current '$primary', target '$target')." >&2
      exit 1
    fi

    if [ "$(yq '(.spec | has("walStorage")) or ((.spec.tablespaces // []) | length > 0)' <<< "$spec")" = "true" ]; then
      echo "$namespace/$cluster spans several volumes per instance; fencing all instances."
      fence='["*"]'
      instances=$(yq '.status.instanceNames[]' <<< "$spec")
    else
      fence=$(PRIMARY="$primary" yq -o json -I 0 '[.status.instanceNames[] | select(. != strenv(PRIMARY))]' <<< "$spec")
      instances=$(yq '.[]' <<< "$fence")
    fi

    if [ -z "$instances" ]; then
      echo "$namespace/$cluster has no replicas; nothing to fence."
      exit 0
    fi

    echo "Fencing $fence in $namespace/$cluster (primary: $primary)."
    kubectl -n "$namespace" annotate clusters.postgresql.cnpg.io "$cluster" --overwrite "cnpg.io/fencedInstances=$fence"

    deadline=$((SECONDS + STOP_TIMEOUT))
    for instance in $instances; do
      until is_stopped "$instance"; do
        if [ "$SECONDS" -ge "$deadline" ]; then
          echo "Timed out waiting for postgres to stop on $namespace/$instance." >&2
          exit 1
        fi
        sleep 2
      done
      echo "$instance stopped."
    done

    # A failover between reading the primary and fencing would mean the new
    # primary is the instance that was just stopped.
    now=$(get_cluster | yq '.status.currentPrimary + "/" + .status.targetPrimary')
    if [ "$now" != "$primary/$primary" ]; then
      echo "Primary of $namespace/$cluster moved while fencing (was $primary, now $now)." >&2
      exit 1
    fi
    ;;
  off)
    # No-op when the annotation isn't set.
    kubectl -n "$namespace" annotate clusters.postgresql.cnpg.io "$cluster" cnpg.io/fencedInstances-
    kubectl -n "$namespace" wait clusters.postgresql.cnpg.io "$cluster" --timeout "$START_TIMEOUT" \
      --for "jsonpath={.status.readyInstances}=$(get_cluster | yq '.spec.instances')"
    ;;
  *)
    echo "Usage: $0 <on|off> <namespace> <cluster>" >&2
    exit 2
    ;;
esac
