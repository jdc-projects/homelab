#!/usr/bin/env sh
# Helm post-render hook for the valkey chart, shared by every release that runs
# the metrics sidecar. The pod isn't Ready until the sidecar is, and the chart
# hardcodes a check every 10s while it starts: most of the outage on a restart.
# Check every second instead (it stops once the sidecar is up).
# stdin = rendered manifests, stdout = patched manifests. Requires
# mikefarah/yq v4 (present on the self-hosted runners and in dev).
set -eu

yq -c '
  (
    select(.kind == "Deployment")
    | with(.spec.template.spec.containers[] | select(.name == "metrics");
        .startupProbe.periodSeconds = 1
        | .startupProbe.failureThreshold = 60)
  )
  // .
'
