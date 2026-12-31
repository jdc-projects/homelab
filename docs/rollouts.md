# Probes and rollouts

Applying a module should not cause an outage. For anything that serves traffic:

- **Readiness** every 5s or so. **Liveness** checks only the process itself, never a
  dependency: a database outage must not restart every app that uses it. Use a TCP check if
  the app's health endpoint looks at its dependencies.
- **Startup probe** every 1-2s with a generous `failureThreshold`, rather than a long
  `initialDelaySeconds`. It stops once it has passed, so it costs nothing afterwards. Sidecars
  count too: the pod isn't Ready until they all are.
- **`preStop` sleep of 5s**, so the old pod keeps serving while Traefik and the Services
  move over. Without it nearly every app here dropped requests on each rollout. The kubernetes
  provider only supports `exec` (`["sleep", "5"]`, which needs a `sleep` binary in the
  image); in charts and CRDs use the native `preStop.sleep.seconds`.
- **Rolling update with `maxUnavailable: 0`.** Use `Recreate` only when two copies can't
  coexist (one writer on a volume).
- **Config changes: annotate the pod template** with a checksum of the ConfigMap/Secret
  (`"checksum/config"`, see `iac/outline/outline.tf`). Never use `replace_triggered_by` on a
  Deployment or Helm release: it deletes it first.
- **Charts with no value for this**: patch with a Helm `postrender` script, and pass
  `args = [filesha256(...)]`, or edits to the script are never applied. It can't reach
  resources a chart installs as hooks. Hooks are also deleted and recreated on every
  upgrade, so turn that off if the chart allows (Sentry's `asHook`).
- **Custom resources**: add a `wait` block to any `kubernetes_manifest` whose operator
  starts something (databases, Kafka, Knative, certificates), normally `condition { type =
  "Ready", status = "True" }`. Not needed for config-only objects (ServiceMonitors,
  middlewares, dashboards).

To check a rollout, poll the app several times a second while applying. If the old pod
predates the `preStop`, the first rollout still drops requests; judge the second.

## Accepted gaps

These have one writer on one volume, so a restart is a short outage. Probes and shutdown
are tuned to keep it short; only replication would remove it.

| Service | Gap when last measured | Removing it would take |
|---|---|---|
| rustfs (Outline, Sentry, Loki, Tempo) | 5-8s | distributed rustfs (4+ volumes) |
| CrowdSec LAPI | ~6s (the edge keeps its cached decisions) | Postgres instead of SQLite, then 2 replicas |
| openldap | ~9s | multi-provider replication |
| Valkey | 4-8s (data survives) | a replica with Sentinel, and clients that support it |
| oCIS nats, search | 7-8s | a 3-node NATS cluster; search can't be replicated |

## Workloads without probes, on purpose

- **No port to check**: `cloudflare-ddns`, `idrac` fan control, `vaultwarden-ldap`, Sentry's
  queue consumers without a chart probe, taskbrokers and taskscheduler. They exit on failure
  and are restarted.
- **OpenBao** has readiness only: its health endpoint can fail while its database is away, and
  a liveness restart would leave it sealed or looping.
- **Operators whose chart has no setting for it**: cert-manager controller and cainjector, ECK,
  mariadb-operator, OpenEBS, the GitHub runner controller, Knative, KubeVirt/CDI, Tigera. They serve no
  user traffic.
