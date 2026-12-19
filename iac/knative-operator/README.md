# knative-operator

Installs the Knative Operator (`knative-operator` chart, pinned in
`knative-operator.tf`). The operator owns the `KnativeServing` and
`KnativeEventing` CRDs and reconciles the installs declared in `iac/knative/`.
Cluster-scoped: it watches all namespaces.

The helm provider uses the embedded Helm SDK, so the deploy workflow does not
need `needs-helm` for this module. The post-render hook below needs
mikefarah/yq v4, which the self-hosted runner image ships.

## kodata overlay (TEMPORARY WORKAROUND for an upstream bug)

> **Remove this overlay once an operator release fixes it.** Everything under
> this heading — `kodata/`, `postrender.sh`, the ConfigMap/postrender/checksum
> in `knative-operator.tf` — goes away together; the module then returns to
> the stock chart.
>
> Check a candidate release with (prints `3` while the bug is present, `0`
> when the three colliding docs are gone):
>
> ```sh
> curl -sL "https://raw.githubusercontent.com/knative/operator/<tag>/cmd/operator/kodata/eventing-source/<minor>/redis/redis-source.yaml" \
>   | grep -cE '^  name: (knative-sources|config-logging|config-observability)$'
> ```
>
> If upstream instead fixes it in the operator (deduplicating extension docs
> against core), the check still prints `3` — so also drop the overlay if a
> release note or PR in `knative/operator` says extension manifests no longer
> collide with core, and confirm by removing it and running the verification
> below. File the upstream issue first so there's something to subscribe to.

One deliberate divergence from stock. A ConfigMap (`kodata/redis-source-1.22.yaml`)
is mounted over the redis eventing-source extension manifest baked into the
operator image at `/var/run/ko/eventing-source/<minor>/redis/redis-source.yaml`.

**Why.** The operator injects every extension resource into the instance
namespace: manifestival's `InjectNamespace` force-sets `metadata.namespace` on
namespaced objects and renames any `Namespace` object. The upstream redis
manifest ships three docs that then collide with core Eventing objects of the
same name in `knative-eventing`:

| Upstream doc | After `InjectNamespace` | Collides with |
|---|---|---|
| `Namespace/knative-sources` | renamed to `knative-eventing` | core `Namespace/knative-eventing` |
| `ConfigMap/config-logging` | namespace forced | core `config-logging` (data identical) |
| `ConfigMap/config-observability` | namespace forced | core `config-observability` (differs only in `_example`) |

Each reconcile applies core-only (`install`) and then core+extensions
(`reconcile`); the two versions overwrote each other on alternating phases, and
each write re-triggered the reconciler. Result: a permanent ~27 s loop that
rewrote the Namespace and both ConfigMaps twice per pass (~4 etcd writes/min,
`_example` flapping, every Eventing component's ConfigMap watcher firing every
~10 s, and ~28 "Updating" log lines/min). Present in every operator release up
to and including `main` as of v1.24.0; not reported upstream at the time of
writing (see "Reporting upstream" below).

**What the overlay is.** The upstream file with exactly those three documents
removed; every other doc is byte-for-byte equivalent (verified by comparing
parsed documents). The redis controller reads the core `config-logging` /
`config-observability` instead, which carry the same effective settings (the
redis copies are `_example`-only). Nothing else about the redis source changes.

**How it's wired.**

- `kubernetes_config_map_v1.kodata_redis_source` holds the file.
- `postrender.sh` adds the volume + mount to the `knative-operator`
  Deployment, since the chart has no `extraVolumes` values. It edits only that
  document and passes everything else through (`(select(...) | ...) // .`).
- A chart-native `podAnnotations` checksum rolls the operator pod whenever the
  file changes. The operator caches manifests by path for the life of the
  process, so a restart is required to pick up a new file.
- Two `lifecycle.precondition`s fail the plan if the ConfigMap name or mount
  path in `postrender.sh` drift from `knative-operator.tf` (the helm provider
  cannot pass env vars to a post-render binary, hence the literals).

**Verifying it still holds.** After an operator restart the loop converges
within one pass. The `knative-eventing` Namespace, `config-logging` and
`config-observability` resourceVersions should be flat, and the operator log
should show at most one `Reconciling KnativeEventing` per external change:

```sh
kubectl -n knative-eventing get ns knative-eventing cm config-logging cm config-observability \
  -o jsonpath='{range .items[*]}{.metadata.name}={.metadata.resourceVersion}{"\n"}{end}'
kubectl -n knative-operator logs deploy/knative-operator --since=90s | grep -c Reconciling
```

## Updating the operator

1. Bump `local.knative_operator_chart_version` in `knative-operator.tf`. The
   kodata path and file name are derived from it (`eventing-source/<minor>/`).
2. Run the "Remove this overlay once…" check at the top of this README against
   the new tag. If it prints `0`, delete the overlay instead of regenerating
   it and skip step 3. Otherwise regenerate the kodata file from the new tag
   and diff against the old one (the header in the file has the one-liner).
3. Update `KODOCS_REDIS_SOURCE_PATH` in `postrender.sh` to the new minor. The
   precondition will fail the plan if you forget.
4. `tofu apply`. The checksum annotation rolls the operator pod.

## Reporting upstream

Filing against `knative/operator`. The substance: extension manifests are
injected into the instance namespace via manifestival `InjectNamespace`
(`SetNamespace` on namespaced kinds, `SetName` on `Namespace`), so any doc in
`cmd/operator/kodata/eventing-source/*/redis/redis-source.yaml` that shares a
kind+name with a core Eventing object collides, and because `install` and
`reconcile` apply different manifest sets the two versions alternate forever.
Repro: `KnativeEventing` with `source.redis.enabled: true`; watch
`knative-eventing/config-observability` flip its `_example` and lose its
`knative.dev/config-propagation` label every ~10 s. Suggested fixes: drop the
`Namespace` + two ConfigMaps from the redis extension manifest (they belong to
the standalone `knative-sources` install and are redundant under the
operator), and/or make the operator deduplicate extension docs against core
with core winning.
