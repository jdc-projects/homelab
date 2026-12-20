#!/usr/bin/env bash
set -euo pipefail

# List the datastores of one CRD that backup mode has to act on, and emit them as a GitHub Actions
# output ("name=[{...}, {...}]").
#
# Usage: discover-datastores-for-backup-mode.sh <resource> <yq-projection> <output-name> [pvc-label] [single-volume]
#   resource     - plural[.group] as accepted by `kubectl get` (e.g.
#                  clusters.postgresql.cnpg.io, kafkas.kafka.strimzi.io)
#   projection   - yq expression applied to each .items[] element; must emit
#                  a JSON object (use -o json -I 0 style-friendly syntax)
#   output-name  - key written to $GITHUB_OUTPUT (e.g. databases, clusters)
#   pvc-label    - optional: the label key the operator sets on the CR's
#                  PVCs, with the CR's name as its value (e.g. cnpg.io/cluster)
#   single-volume - optional: "live" also drops a CR that has exactly one
#                  volume (see below). Needs pvc-label
#
# Stopping a workload velero never snapshots is pointless churn, and for
# some (a Kafka others write to) it loses data. So a CR is dropped when:
#   - its namespace is labeled velero.io/exclude-from-backup=true, or
#   - pvc-label is given, the CR has PVCs, and velero skips every one of them:
#     each is labeled velero.io/exclude-from-backup=true or uses a storage
#     class that velero's resource-policy ConfigMap skips (a MariaDB set up with
#     iac/modules/mariadb, for one), or
#   - single-volume is "live" and all of the CR's data is on one volume. That
#     is one atomic ZFS snapshot, which a crash-safe store recovers from like a
#     power cut, so it can stay up. With several volumes, each would be captured
#     at a different moment, so those still have to stop.
# A CR with any backed-up PVC, or no PVCs found, is kept, so a wrong label key
# or an unreadable policy falls back to stopping it. An empty result
# emits an empty value ("name=") so downstream `if: outputs.name != ''` gates
# skip.
#
# Local testing: run with KUBECONFIG set and no GITHUB_OUTPUT; the result is
# printed to stdout.

resource="$1"
projection="$2"
output_name="$3"
pvc_label="${4:-}"
single_volume="${5:-}"

kubectl get "$resource" -A -o yaml > clusters.yml

EXCLUDED_NS=$(kubectl get ns -l velero.io/exclude-from-backup=true -o jsonpath='{.items[*].metadata.name}' | tr ' ' ',')
# __none__ sentinel: yq's env() errors on an empty/unset variable.
export EXCLUDED_NS="${EXCLUDED_NS:-__none__}"

# "<namespace>/<name>" of each CR that can be left running.
KEPT_UP_CRS=""
if [ -n "$pvc_label" ]; then
  skipped_classes=$(kubectl -n velero get configmap resource-policy -o jsonpath='{.data.resource-policy\.yaml}' 2>/dev/null |
    yq '[.volumePolicies[] | select(.action.type == "skip") | .conditions.storageClass[]] | .[]' 2>/dev/null || true)
  if [ -z "$skipped_classes" ]; then
    echo "No storage classes skipped by velero's resource-policy; storage class check off." >&2
  fi
  # Stands in for the class of a PVC velero skips by label.
  skipped_classes=$(printf '%s\n' "$skipped_classes" "label:velero.io/exclude-from-backup" | sed '/^$/d')
  kubectl get pvc -A -l "$pvc_label" -o yaml > pvcs.yml
  for cr in $(yq '.items[] | .metadata.namespace + "/" + .metadata.name' clusters.yml); do
    # Storage class of each volume. Unbound PVCs (e.g. the OpenSearch
    # operator's leftover bootstrap one) hold no data.
    classes=$(NS="${cr%%/*}" NAME="${cr#*/}" LABEL="$pvc_label" yq '.items[]
      | select(.metadata.namespace == strenv(NS) and .metadata.labels[strenv(LABEL)] == strenv(NAME))
      | select(.status.phase == "Bound")
      | if .metadata.labels["velero.io/exclude-from-backup"] == "true" then "label:velero.io/exclude-from-backup" else .spec.storageClassName end' pvcs.yml)
    [ -n "$classes" ] || continue
    if [ -n "$skipped_classes" ] && [ -z "$(grep -vxF -f <(printf '%s\n' "$skipped_classes") <<< "$classes")" ]; then
      echo "Skipping $cr: velero backs up none of its volumes ($(sort -u <<< "$classes" | paste -sd ' ' -))." >&2
    elif [ "$single_volume" = "live" ] && [ "$(wc -l <<< "$classes")" -eq 1 ]; then
      echo "Skipping $cr: its only volume can be snapshotted live." >&2
    else
      continue
    fi
    KEPT_UP_CRS="${KEPT_UP_CRS:+$KEPT_UP_CRS,}$cr"
  done
fi
export KEPT_UP_CRS="${KEPT_UP_CRS:-__none__}"

yq ".items[]
  | .metadata.namespace as \$ns
  | (\$ns + \"/\" + .metadata.name) as \$id
  | select((env(EXCLUDED_NS) | split(\",\") | map(. == \$ns) | any) | not)
  | select((strenv(KEPT_UP_CRS) | split(\",\") | map(. == \$id) | any) | not)
  | $projection" clusters.yml -o json -I 0 > dbs.json

sed -i '{:q;N;s/\n/, /g;t q}' dbs.json
sed -i 's#^#[#' dbs.json
sed -i 's#$#]#' dbs.json
truncate -s -1 dbs.json

echo "$output_name=$(cat dbs.json)" >> "${GITHUB_OUTPUT:-/dev/stdout}"
