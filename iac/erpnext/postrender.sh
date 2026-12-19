#!/usr/bin/env sh
# Helm post-render hook for helm_release.erpnext: the chart has no value for a
# preStop hook. The delay keeps the old pod serving while the Service moves over
# to the new one; without it an update drops requests. (Native sleep: not every
# image has a shell.) stdin = rendered manifests, stdout = patched manifests.
# Requires mikefarah/yq v4 (present on the self-hosted runners and in dev).
set -eu

yq -c '
  (
    select(.kind == "Deployment" and (.metadata.name | test("^(erpnext-nginx|erpnext-gunicorn|erpnext-socketio)$")))
    | .spec.template.spec.containers[0].lifecycle.preStop.sleep.seconds = 5
  )
  // .
'
