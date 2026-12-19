#!/usr/bin/env sh
# Helm post-render hook for helm_release.ocis: adds what the chart has no
# values for. stdin = rendered manifests, stdout = patched manifests. Requires
# mikefarah/yq v4 (present on the self-hosted runners and in dev).
#
# - readinessProbe on every Deployment. The chart only sets a livenessProbe, so
#   a rollout counted a new pod as ready the moment its process started. It
#   checks that the service's own port accepts connections (/healthz for the
#   few that serve nothing), NOT /readyz: that tests dependencies, so a NATS
#   restart would take every service out at once, and on `graph` it always
#   fails (it dials the LDAP host without a port).
# - an init container that waits for NATS, on everything except NATS itself.
#   Services exit at once if they can't register with it, so when one rollout
#   restarts NATS too they used to crash-loop until it was back.
# - a short preStop delay on `proxy`, the pod Traefik routes to, so it keeps
#   serving while Traefik drops it from its endpoints.
set -eu

yq -c '
  (
    select(.kind == "Deployment")
    | .spec.template.spec.containers[0] |= (
        . as $c
        | ([$c.ports[] | select(.name != "metrics-debug") | .name] | .[0]) as $port
        | .readinessProbe = {"periodSeconds": 2, "timeoutSeconds": 2, "failureThreshold": 3}
        | with(select($port != null); .readinessProbe.tcpSocket.port = $port)
        | with(select($port == null); .readinessProbe.httpGet = {"path": "/healthz", "port": "metrics-debug"})
      )
    | with(select(.metadata.name != "nats"); .spec.template.spec.initContainers = [{
        "name": "wait-for-nats",
        "image": "busybox:stable",
        "command": ["sh", "-c", "until nc -z -w 1 nats 9233; do sleep 1; done"],
        "resources": {
          "requests": {"cpu": "10m", "memory": "16Mi"},
          "limits": {"cpu": "200m", "memory": "32Mi"}
        }
      }] + (.spec.template.spec.initContainers // []))
    | with(select(.metadata.name == "proxy"); .spec.template.spec.containers[0].lifecycle.preStop.exec.command = ["sleep", "5"])
  )
  // .
'
