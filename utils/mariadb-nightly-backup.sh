#!/usr/bin/env bash
set -euo pipefail

# Take every nightly MariaDB backup, just before the velero backup starts.
#
# Usage: mariadb-nightly-backup.sh <run-id>
#   run-id - unique per run (e.g. the workflow run id). The operator starts a
#            backup each time spec.schedule.onDemand changes to a new value.
#
# A MariaDB set up with iac/modules/mariadb-nightly-backup stays up through the
# nightly backup: its PhysicalBackup (labeled homelab.jdc/nightly-backup=true)
# copies it online to a volume, and velero backs up only that volume. After a
# restore, Tofu recreates the MariaDB and it rebuilds itself from the volume
# (spec.bootstrapFrom). Running the backup here, rather than on a timer, keeps it
# within a couple of minutes of the velero snapshots of the app's other volumes.
#
# All backups run at once. Exits non-zero if any fails or times out; the others
# still finish.

run_id="$1"
timeout_s="${BACKUP_TIMEOUT_S:-1800}"

kubectl get physicalbackups.k8s.mariadb.com -A -l homelab.jdc/nightly-backup=true -o yaml > nightly-pbs.yml
pbs=$(yq '.items[] | .metadata.namespace + "/" + .metadata.name + "/" + .metadata.uid' nightly-pbs.yml)
if [ -z "$pbs" ]; then
  echo "No nightly MariaDB backups."
  exit 0
fi

# The backup's Jobs, oldest first, so the one started below is the only new name.
jobs_of() { # namespace uid
  kubectl -n "$1" get jobs -o yaml | UID_="$2" yq '[.items[] | select(.metadata.ownerReferences[].uid == strenv(UID_))]
    | sort_by(.metadata.creationTimestamp) | .[].metadata.name'
}

mkdir -p nightly-jobs-before
while IFS=/ read -r ns name uid; do
  jobs_of "$ns" "$uid" > "nightly-jobs-before/$uid"
  kubectl -n "$ns" patch physicalbackups.k8s.mariadb.com "$name" --type=merge \
    -p "{\"spec\":{\"schedule\":{\"onDemand\":\"$run_id\"}}}"
done <<< "$pbs"

failed=0
deadline=$((SECONDS + timeout_s))
while IFS=/ read -r ns name uid; do
  job=""
  result=""
  while [ "$SECONDS" -lt "$deadline" ]; do
    if [ -z "$job" ]; then
      job=$(jobs_of "$ns" "$uid" | grep -vxF -f "nightly-jobs-before/$uid" | tail -n 1 || true)
    fi
    if [ -n "$job" ]; then
      result=$(kubectl -n "$ns" get job "$job" -o yaml | yq '.status.conditions[] | select(.status == "True" and (.type == "Complete" or .type == "Failed")) | .type')
      [ -n "$result" ] && break
    fi
    sleep 5
  done
  if [ "$result" = "Complete" ]; then
    echo "$ns/$name: backed up (job $job)."
  else
    echo "::error::$ns/$name: backup ${result:-timed out}${job:+ (job $job)}." >&2
    [ -n "$job" ] && kubectl -n "$ns" logs "job/$job" --all-containers --tail=30 >&2 || true
    failed=1
  fi
done <<< "$pbs"
exit "$failed"
