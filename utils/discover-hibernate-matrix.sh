#!/usr/bin/env bash
set -euo pipefail

# Discover the hibernation matrix for one CRD and emit it as a GitHub Actions
# output ("name=[{...}, {...}]").
#
# Usage: discover-hibernate-matrix.sh <resource> <yq-projection> <output-name> [pvc-label]
#   resource     - plural[.group] as accepted by `kubectl get` (e.g.
#                  clusters.postgresql.cnpg.io, kafkas.kafka.strimzi.io)
#   projection   - yq expression applied to each .items[] element; must emit
#                  a JSON object (use -o json -I 0 style-friendly syntax)
#   output-name  - key written to $GITHUB_OUTPUT (e.g. databases, clusters)
#   pvc-label    - optional: the label key the operator sets on the CR's
#                  PVCs, with the CR's name as its value (e.g. cnpg.io/cluster)
#
# Hibernating a workload velero never snapshots is pointless churn, and for
# some (a Kafka others write to) it loses data. So a CR is dropped when:
#   - its namespace is labeled velero.io/exclude-from-backup=true, or
#   - pvc-label is given, the CR has PVCs, and every one of them uses a
#     storage class that velero's resource-policy ConfigMap skips.
# A CR with any backed-up PVC, or no PVCs found, is kept, so a wrong label key
# or an unreadable policy falls back to hibernating as before. An empty result
# emits an empty value ("name=") so downstream `if: outputs.name != ''` gates
# skip.
#
# Local testing: run with KUBECONFIG set and no GITHUB_OUTPUT; the result is
# printed to stdout.

resource="$1"
projection="$2"
output_name="$3"
pvc_label="${4:-}"

kubectl get "$resource" -A -o yaml > clusters.yml

EXCLUDED_NS=$(kubectl get ns -l velero.io/exclude-from-backup=true -o jsonpath='{.items[*].metadata.name}' | tr ' ' ',')
# __none__ sentinel: yq's env() errors on an empty/unset variable.
export EXCLUDED_NS="${EXCLUDED_NS:-__none__}"

# "<namespace>/<name>" of each CR whose volumes velero skips entirely.
UNBACKED_CRS=""
if [ -n "$pvc_label" ]; then
  skipped_classes=$(kubectl -n velero get configmap resource-policy -o jsonpath='{.data.resource-policy\.yaml}' 2>/dev/null |
    yq '[.volumePolicies[] | select(.action.type == "skip") | .conditions.storageClass[]] | .[]' 2>/dev/null || true)
  if [ -z "$skipped_classes" ]; then
    echo "No storage classes skipped by velero's resource-policy; volume check off." >&2
  else
    kubectl get pvc -A -l "$pvc_label" -o yaml > pvcs.yml
    for cr in $(yq '.items[] | .metadata.namespace + "/" + .metadata.name' clusters.yml); do
      classes=$(NS="${cr%%/*}" NAME="${cr#*/}" LABEL="$pvc_label" yq '.items[]
        | select(.metadata.namespace == strenv(NS) and .metadata.labels[strenv(LABEL)] == strenv(NAME))
        | .spec.storageClassName' pvcs.yml | sort -u)
      [ -n "$classes" ] || continue
      if [ -z "$(grep -vxF -f <(printf '%s\n' "$skipped_classes") <<< "$classes")" ]; then
        echo "Skipping $cr: velero backs up none of its volumes ($(echo $classes))." >&2
        UNBACKED_CRS="${UNBACKED_CRS:+$UNBACKED_CRS,}$cr"
      fi
    done
  fi
fi
export UNBACKED_CRS="${UNBACKED_CRS:-__none__}"

yq ".items[]
  | .metadata.namespace as \$ns
  | (\$ns + \"/\" + .metadata.name) as \$id
  | select((env(EXCLUDED_NS) | split(\",\") | map(. == \$ns) | any) | not)
  | select((strenv(UNBACKED_CRS) | split(\",\") | map(. == \$id) | any) | not)
  | $projection" clusters.yml -o json -I 0 > dbs.json

sed -i '{:q;N;s/\n/, /g;t q}' dbs.json
sed -i 's#^#[#' dbs.json
sed -i 's#$#]#' dbs.json
truncate -s -1 dbs.json

echo "$output_name=$(cat dbs.json)" >> "${GITHUB_OUTPUT:-/dev/stdout}"
