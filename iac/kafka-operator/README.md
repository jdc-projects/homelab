# Kafka operator

[Strimzi](https://strimzi.io/) (the `strimzi-kafka-operator` chart) watching
all namespaces: the CRDs for Kafka, KafkaNodePool and the rest, and the
cluster operator that runs Kafka clusters from them. The only cluster so far
is `sentry/kafka` (see `iac/sentry`).

## Layout

- `kafka-operator.tf` — the upgrade chain, in order: the v1 API conversion,
  this version's CRDs, a managed-fields fix, then the operator itself.
- `crds/` — the chart's CRDs, copied verbatim from the pinned version.
- `v1-api-conversion-job.yaml.tftpl` — the one-off Job that runs Strimzi's
  v1 API conversion tool against the cluster.
- `strimzi-managed-fields.sh` — clears managed fields recorded under an API
  version the CRDs no longer serve.
- `main.tf` — namespace and providers; `servicemonitor.tf`, `dashboards.tf` —
  the operator's own metrics.

## Applying takes four steps

They run in order on every `strimzi_version` bump, and each is a no-op when it
has nothing to do, so an ordinary re-apply only touches the Helm release.

1. **v1 API conversion.** Strimzi 1.0 dropped the `v1beta2` API, and it cannot
   simply be swapped: the objects and the CRDs' storage version have to be
   rewritten first. A Job runs Strimzi's own tool (`convert-resource`, then
   `crd-upgrade`, in the order its docs give) from the last operator image that
   ships it, 1.0.1. It is skipped unless the `kafkas` CRD still stores its
   objects as something other than `v1` - so never on a fresh install, and
   never again once it has run.
2. **CRDs.** Helm installs a chart's CRDs once and never upgrades them, so
   they are vendored in `crds/` and applied server-side for the pinned version
   (`040-Crd-kafka.yaml` is ~350KB, over the limit for a client-side apply),
   the same way `iac/github-org-runners` does for the ARC CRDs.
3. **Managed fields.** Every `managedFields` entry records the API version its
   fields were captured in, and an apply converts the object to each entry's
   version to work out what that manager owns. Once `v1beta2` is gone from the
   CRDs, any entry still recorded in it makes the whole apply fail with
   `request to convert CR to an invalid group/version`
   ([kubernetes/kubernetes#111937](https://github.com/kubernetes/kubernetes/issues/111937)).
   Step 1's re-save of every object does not clear them. Plain updates are not
   affected, so the operator keeps working; server-side apply is, which is how
   this repo writes to these objects. `strimzi-managed-fields.sh` asks the API
   server, with a dry-run, which objects fail that way and clears their managed
   fields.
4. **The operator**, on top of the converted objects, this version's CRDs and
   objects that apply cleanly.

### The one follow-up step 3 needs

On the first apply to an object with no managed fields, the API server
attributes everything already on it to a stand-in manager named
`before-first-apply`, and rejects an apply that changes an existing field as a
conflict with it. So the first apply of a cleared object that changes something
- `iac/sentry` setting the Kafka version, for instance - has to be forced once:
add a `field_manager` block with `force_conflicts = true` to the
`kubernetes_manifest`, apply, then take the block out again. Applies that only
add or restate fields need nothing.

## Bumping

1. Kafka clusters' `spec.kafka.version` has to be supported by the new
   operator, or it reports `UnsupportedKafkaVersionException` and reconciles
   nothing. Move those in the same deploy; 1.4.0 supports Kafka 4.3.0-4.4.0.
2. Update `strimzi_version` in `kafka-operator.tf`.
3. Refresh the CRDs:
   ```bash
   helm pull strimzi/strimzi-kafka-operator --version <version> --untar
   cp strimzi-kafka-operator/crds/*.yaml crds/
   ```
4. `KUBECONFIG=../cluster.yml sh strimzi-managed-fields.sh --check` afterwards
   reports anything that still fails an apply. It exits 1 if so.

The steps need nothing beyond `kubectl`, which is on the runners the other
modules that shell out already use, and take `../cluster.yml` as the kubeconfig
like they do.

## Observability

The operator exposes `/metrics` on port 8080: `servicemonitor.tf` points
Prometheus at it, and `dashboards.tf` installs the Strimzi dashboard through
`modules/grafana-dashboard`. Kafka's own JMX metrics are the consuming module's
job (`iac/sentry/kafka.tf`).

## Nightly backup

A cluster with a backed-up volume stays up if it has only one (a single node with
no JBOD). With more than one it stops fully, along with this operator.

Strimzi keeps the Kafka cluster ID only in the `Kafka` resource's status, which
velero doesn't restore by default. Without it, Strimzi generates a new ID that
doesn't match the one on the volume. To restore a Kafka whose volume is backed
up, set `restoreStatus.includedResources: [kafkas.kafka.strimzi.io]` on the
velero `Restore`. `iac/velero-restore` doesn't, as no such Kafka exists yet
(Sentry's is recreated empty).
