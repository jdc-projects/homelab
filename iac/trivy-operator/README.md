# trivy-operator

Installs Trivy Operator (chart `trivy-operator`) in the `trivy-operator`
namespace. It continuously scans every workload's container images for
vulnerabilities and exposed secrets, and audits workload manifests for
misconfigurations, writing the results as report CRs next to each workload.

There is no UI in the operator itself. The Grafana dashboard and the alerts
live in `iac/prometheus/` (see below).

## What gets recorded

Only **HIGH and CRITICAL findings that have a fix available**
(`trivy.severity` + `trivy.ignoreUnfixed` in `trivy-operator.tf`). Lower
severities and unfixed findings are not scanned into the reports or the
metrics, so a panel showing 0 means "nothing fixable at HIGH/CRITICAL", not
"clean". Change the two values to widen it; expect the reports (CRs in etcd,
rebuilt daily), the dashboard and the number of per-CVE series to grow a lot.

Reports are rebuilt every 24h and whenever a workload changes.

## Using it

```sh
# One report per workload, named after its owner (<kind>-<name>-<container>)
kubectl get vulnerabilityreports -A

# The fixable criticals in one report
kubectl get vulnerabilityreport -n <namespace> <report> -o json \
  | jq '.report.vulnerabilities[] | select(.severity == "Critical") | {vulnerabilityID, resource, installedVersion, fixedVersion}'

kubectl get exposedsecretreports -A
kubectl get configauditreports -A

# What the operator itself is failing on
kubectl -n trivy-operator logs deploy/trivy-operator | grep '"level":"error"'
```

A failed scan is **not retried straight away**: the workload is left without
a report until its next reconcile, i.e. a change to the workload, the daily
rebuild, or an operator restart (any change to the chart's config restarts
it, which is the cheap way to force a full re-scan).

When checking coverage, match reports to workloads by **ownerReference**, not
by name. A workload whose name is longer than 63 characters (the sentry
`snuba-subscription-consumer-generic-metrics-*` Deployments' ReplicaSets are
68) cannot be used as a label value, so its reports are named
`replicaset-<hash>` and carry `trivy-operator.resource.name-hash` instead of
`trivy-operator.resource.name`. They are scanned like everything else; a
name-based check just misses them. Workloads scaled to zero are not scanned.

## Configuration choices

- **Built-in trivy-server** (`operator.builtInTrivyServer`): one StatefulSet
  downloads the vulnerability DB and serves every scan job. The chart's
  default Standalone mode downloads it per scan job.
- **emptyDir for the DB cache** (`trivy.storageClassEnabled: false`): the DB
  is a rebuildable cache and the cluster has no default StorageClass, so the
  chart's 5Gi PVC would never bind.
- **Docker Hub through `mirror.gcr.io`** (`trivy.registry.mirror`). Scan jobs
  pull manifests and layers straight from registries, not through the node's
  containerd cache, and Docker Hub allows an anonymous IP about 10 pulls an
  hour. Every `docker.io` scan past that failed with `UNAUTHORIZED`, and with
  daily rebuilds it would keep failing. The mirror is a pull-through cache of
  Docker Hub: no auth, no limit on cached images, and already where this
  chart gets its own images and DB. Uncached images are fetched from Docker
  Hub on first request and can return `429` until cached, which shows up as a
  failed scan that the next rebuild picks up.
- **2 scan jobs at a time** (`operator.scanJobsConcurrentLimit`, chart default
  10). Single node, with etcd on the same volume as the scan jobs' scratch
  space (`k3s/README.md`). At 10 wide the namespace wrote up to 170 MB/s and
  etcd p99 fsync/commit sat near 1s, and the first full pass took k3s down:
  seven scan pods finished within seven seconds, the kubelet deleted their
  scratch (each is an unpacked image filesystem), disk writes on etcd's
  volume went from ~600/s to ~4,700/s, etcd's WAL fsyncs stretched to
  1.4-3.0s, the embedded controller-manager missed its leader lease and k3s
  exited for systemd to restart. It is the teardown, not the scan, that
  hurts, so the limit is what bounds it. A full pass takes about 30 minutes.

  The scratch cannot be moved off etcd's volume from here, so do not go
  looking for a way: the scan job's `/tmp` is a disk-backed `emptyDir`
  hard-coded in the operator, Trivy unpacks layers under `$TMPDIR` (so
  `/tmp`), and the chart offers no way to set an environment variable on
  scan containers, only extra volumes (`scanJobCustomVolumes`), and a second
  mount at `/tmp` is rejected. It needs an upstream knob.
- **2 CPU / 2Gi limits for scan jobs** (`trivy.resources`): scan jobs generate
  the SBOM client-side, so time and memory scale with image size. The chart's
  500m / 500M OOM-killed the scan of the runner image and left the convertx
  image taking longer than the job timeout.
- **15m scan job timeout** (`operator.scanJobTimeout`, chart default 5m). A
  job older than this is deleted where it stands and **nothing is logged**;
  the workload just never gets a report. convertx was being killed exactly 5
  minutes in on every attempt.
- **SBOM generation off** (`operator.sbomGenerationEnabled`). On (the
  default), every scan also writes an `SbomReport` CR holding the image's
  full CycloneDX bill of materials, which nothing here reads (it is only
  needed for cluster-wide SBOM caching). It cost 89MB of etcd for 328 reports,
  four times the VulnerabilityReports themselves, and for the bigger images
  the SBOM exceeded etcd's 1.5MB request limit, so the operator logged
  `etcdserver: request is too large` and rescanned those workloads forever.
  It is also what makes the scanner enumerate every package.
- **Infra assessment and CIS compliance off**: both run the node-collector
  job, whose checks assume a kubeadm layout (`/etc/kubernetes`,
  `/var/lib/etcd`, ...). k3s keeps all of that under `/var/lib/rancher/k3s`,
  so the reports would be a wall of inapplicable failures.
- **Per-CVE metrics on** (`operator.metricsVulnIdEnabled`): one
  `trivy_vulnerability_id` series per CVE per image, for the dashboard's CVE
  table and the `TrivyNewCriticalCVE` alert. This is the expensive part: about
  39k series, 12% of everything Prometheus scrapes, because each workload
  using an image emits its own copy (the `erpnext-extended` image alone is
  13.8k across its 12 workloads). The operator rebuilds every series on each
  scrape, so the ServiceMonitor scrapes it every 60s rather than the global
  30s. Turning it off leaves the per-image counts, dashboard and level alarm
  intact and loses the CVE table and the new-CVE alert.
- **All namespaces are scanned**, including the ephemeral CI runner and Coder
  workspace pods. That is cheap in client-server mode and means their images
  are alertable like any other; `excludeNamespaces` is the knob if it ever
  turns into churn.
- **`minio/mc` is excluded** (`trivyOperator.excludeImages`). The tag the
  rustfs-provision jobs use is not published on Docker Hub, quay.io or ECR;
  the pod runs from a copy cached on the node, so Trivy can never fetch it and
  would retry it forever. The patterns are `filepath.Match` globs applied
  **after** the registry mirror rewrite, so they have to match
  `mirror.gcr.io/minio/mc:<tag>`: a bare `minio/mc:*` never matches anything
  here.
- The namespace is excluded from Velero backups: everything in it is
  regenerated by rescanning.

Values go through `values`, never `set`: helm splits `set` values on commas,
and `trivy.severity` is a comma-separated list.

## Where to look

- **Grafana**: "Trivy Operator - Vulnerabilities" (folder `trivy-operator`),
  vendored from grafana.com #16337 - see `grafana-dashboards.tf` for the local
  changes.
- **Alerts** (`iac/prometheus/rules/trivy.yaml`):
  - `TrivyCriticalVulnerabilities` (critical): any image with a Critical.
    Per image, all namespaces. Stays firing until patched. Alertmanager groups
    by namespace, so the first pass is one email per affected namespace
    (~30); its dedicated route in `iac/prometheus/prometheus.tf` then repeats
    weekly instead of every 12h, and a new image only re-sends its own
    namespace's group.
  - `TrivyNewCriticalCVE` (critical): a Critical CVE ID that was not in the
    cluster a day ago, deduplicated across images. Resolves itself after ~24h.
    The first pass emails every existing CVE as new, in one email.
  - `TrivyExposedSecrets` (critical): a Critical exposed secret in an image.
  - `TrivyOperatorNoReports` (warning): no reports at all.

## Not supported

- **Host OS packages.** Trivy Operator cannot scan the node's OS packages for
  CVEs: its node-collector only collects config for CIS checks, and the
  feature is still an open request upstream -
  https://github.com/aquasecurity/trivy-operator/issues/1471. When it lands,
  wire it in here. The interim option is a CronJob running
  `trivy rootfs --pkg-types os --scanners vuln` against the node's `/`
  (read-only hostPath), skipping `/var/lib/rancher` (containerd's image
  snapshots) and `/var/lib/kubelet`, with counts published to node-exporter's
  textfile collector. Not done: with the host auto-patched daily it mostly
  restates `unattended-upgrades`. Until then the only host signal is the
  pending-update state from `k3s/unattended-upgrades.tf`
  (`node_reboot_required`, `node_kernel_upgrade_pending`,
  `node_service_restart_pending`), on the dashboard's "Node updates" row.
- **Tracing and Sentry**: the operator has no OTel instrumentation hook and
  does not bundle the Sentry SDK. Metrics are the only signal it exports, via
  its ServiceMonitor.

## Updating

- **Chart**: bump `version` in `trivy-operator.tf`. The CRDs ship in the
  chart's `crds/` directory, which Helm installs once and never upgrades, so
  if the release notes mention CRD changes apply them by hand first:
  `kubectl apply -f <chart>/crds/`.
- **Dashboard**: download the new revision from grafana.com, re-apply the two
  local changes listed in `grafana-dashboards.tf`, and diff.
