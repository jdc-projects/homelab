#!/usr/bin/env sh
# Helm post-render hook for helm_release.crowdsec: sets what the chart has no
# values for. stdin = rendered manifests, stdout = patched manifests. Requires
# mikefarah/yq v4 (present on the self-hosted runners and in dev).
#
# - appsec preStop: keeps the old engine answering for a few seconds while the
#   Service moves over to the new one; a refused call is a 403 at the edge
#   (fail-closed).
# - lapi startupProbe: LAPI is Recreate (SQLite on one volume), so poll every
#   second while it starts. The chart hardcodes every 10s.
set -eu

yq -c '
  (
    select(.kind == "Deployment" and .metadata.name == "crowdsec-appsec")
    | .spec.template.spec.containers[0].lifecycle.preStop.exec.command = ["sleep", "5"]
  )
  // (
    select(.kind == "Deployment" and .metadata.name == "crowdsec-lapi")
    | .spec.template.spec.containers[0].startupProbe.periodSeconds = 1
    | .spec.template.spec.containers[0].startupProbe.failureThreshold = 300
  )
  // .
'
