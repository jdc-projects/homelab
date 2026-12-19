# Grafana Tempo — distributed trace backend (tempo-distributed chart).
#
# Storage: an inline RustFS instance (this module) provides the S3 backend,
# matching the per-service RustFS convention used by iac/outline and
# iac/posthog. The bucket is created by kubernetes_job.rustfs_provision
# BEFORE this release installs (see depends_on below), so Tempo always starts
# against an existing bucket. This avoids the bundled-MinIO chicken-and-egg
# (bucket created by a post-install hook that only runs after Tempo pods are
# ready -> deadlock under helm --wait) and lets the release ship with the
# standard `wait = true`.
#
# Receivers: the distributor accepts OTLP grpc (4317) + http (4318); the
# OpenTelemetryCollector (iac/otel-collector/) exports traces here.
# Grafana queries the query-frontend HTTP API on :3200 (see
# grafana-datasource.tf).
resource "helm_release" "tempo" {
  name = "tempo"

  # The OSS tempo-distributed chart moved to grafana-community on 2026-01-30;
  # the copy in grafana/helm-charts is deprecated and frozen at 1.61.3 (Tempo
  # 2.9.0, which carries CVE-2025-68121 and CVE-2026-33186). 1.61.3 renders
  # byte-identically from either repo, so the move is a no-op on its own.
  # 2.26.1 is the last chart on the 2.10 line (Tempo 2.10.7, memcached
  # 1.6.43-alpine, memcached-exporter v0.16.0; all three scan clean). 3.x
  # is Tempo 3.0, which moves the write path onto Kafka.
  # 2.26.2 is skipped: its provenance digest does not match the index entry,
  # so Helm refuses to use it.
  #
  # Upgrading 1.61.3 -> 2.26.1 needed a one-off: the chart turns the memcached
  # Service headless and changes the memcached StatefulSet's serviceName, both
  # immutable, so Helm can neither patch them nor replace them (--force only
  # PUTs). They were deleted by hand first (`kubectl -n tempo delete
  # svc/tempo-memcached sts/tempo-memcached`; a cache, no PVC) and the
  # release then recreated them. Done on 2026-12-08.
  repository = "https://grafana-community.github.io/helm-charts"
  chart      = "tempo-distributed"
  version    = "2.26.1"

  namespace = kubernetes_namespace.tempo.metadata[0].name

  # Safe because the tempo-traces bucket is guaranteed to exist before this
  # release installs (kubernetes_job.rustfs_provision in depends_on). Helm
  # waits for all Tempo pods to be ready; no deadlock.
  wait    = true
  timeout = 600

  set = [
    # --- Receivers: OTLP grpc + http on the distributor ---------------------
    {
      name  = "traces.otlp.grpc.enabled"
      value = "true"
    },
    {
      name  = "traces.otlp.http.enabled"
      value = "true"
    },

    # --- Storage: inline RustFS instance as the S3 backend ------------------
    {
      name  = "storage.trace.backend"
      value = "s3"
    },
    {
      name  = "storage.trace.s3.bucket"
      value = local.rustfs_bucket_name
    },
    {
      name  = "storage.trace.s3.endpoint"
      value = "rustfs-svc:9000"
    },
    {
      name  = "storage.trace.s3.insecure"
      value = "true"
    },

    # --- Ingester WAL on a PVC so in-flight traces survive restarts ---------
    {
      name  = "ingester.persistence.enabled"
      value = "true"
    },
    {
      name  = "ingester.persistence.size"
      value = "10Gi"
    },
    {
      name  = "ingester.persistence.storageClass"
      value = "openebs-zfs-localpv-random-no-backup"
    },

    # --- Single-node footprint (replication_factor must follow replicas) ----
    {
      name  = "ingester.replicas"
      value = "1"
    },
    {
      name  = "ingester.config.replication_factor"
      value = "1"
    },

    # --- Retention: 14d -----------------------------------------------------
    {
      name  = "compactor.config.compaction.block_retention"
      value = "336h"
    },

    # --- Metrics generator --------------------------------------------------
    # Powers Grafana Traces Drilldown: TraceQL metrics queries (rate(),
    # latency histograms) and the generated span/service-graph metrics are
    # produced by this component. Without it those queries fail with
    # "error finding generators: empty ring".
    {
      name  = "metricsGenerator.enabled"
      value = "true"
    },
    {
      name  = "metricsGenerator.replicas"
      value = "1"
    },
    # The chart defaults to a REQUIRED podAntiAffinity (spread replicas across
    # nodes). On this single-node cluster that deadlocks rolling updates - the
    # surge pod can't schedule while the old pod runs. Empty disables it, same
    # pattern as the affinity overrides in iac/grafana/loki.tf.
    {
      name  = "metricsGenerator.affinity"
      value = ""
    },
    # Run the metrics-generator as a StatefulSet (not the default Deployment):
    # a 1-replica StatefulSet rolls by terminating pod-0 then recreating it
    # (no two pods coexist), so rolling updates never trip the anti-affinity
    # rule on this single node. Also makes the persistence PVC below apply
    # properly (volumeClaimTemplate) instead of a Deployment's emptyDir.
    {
      name  = "metricsGenerator.kind"
      value = "StatefulSet"
    },
    # WAL PVC so metrics-generator state survives restarts (matches ingester).
    {
      name  = "metricsGenerator.persistence.enabled"
      value = "true"
    },
    {
      name  = "metricsGenerator.persistence.size"
      value = "10Gi"
    },
    {
      name  = "metricsGenerator.persistence.storageClass"
      value = "openebs-zfs-localpv-random-no-backup"
    },

    # --- Self-monitoring scraped by the select-all Prometheus ---------------
    {
      name  = "metaMonitoring.serviceMonitor.enabled"
      value = "true"
    },
  ]

  # Per-tenant enablement: route traces to the metrics-generator with all three
  # processors. The chart deploys the component on metricsGenerator.enabled
  # but does NOT enable generation per tenant - without this the empty-ring
  # error clears but the queries return nothing. (Chart README:767,1140.)
  #   - local-blocks:  powers the TraceQL metrics-query API (rate(),
  #                    quantile_over_time) that Grafana Traces Drilldown uses.
  #                    Without it Drilldown errors "localblocks processor not
  #                    found" (after the ring is populated).
  #   - service-graphs: powers the service-graph / topology views.
  #   - span-metrics:   classic RED metrics -> Prometheus (traces_spanmetrics_*).
  set_list = [
    {
      name = "overrides.defaults.metrics_generator.processors"
      value = [
        "local-blocks",
        "service-graphs",
        "span-metrics",
      ]
    },
  ]

  set_sensitive = [
    # RustFS root creds are reused as Tempo's S3 access/secret keys
    # (single-tenant homelab -> no separate app user), matching the outline
    # RustFS pattern.
    {
      name  = "storage.trace.s3.access_key"
      value = random_password.rustfs_root_username.result
    },
    {
      name  = "storage.trace.s3.secret_key"
      value = random_password.rustfs_root_password.result
    },
  ]

  # Bucket must exist before Tempo installs, else Tempo crash-loops at startup
  # ("bucket does not exist") and helm --wait deadlocks.
  depends_on = [kubernetes_job.rustfs_provision]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      # Start the new pod before stopping the old one (the chart does the
      # opposite). query-frontend is hardcoded that way in the chart.
      compactor = {
        strategy = { rollingUpdate = { maxSurge = 1, maxUnavailable = 0 } }
        resources = {
          requests = { cpu = "75m", memory = "512Mi" }
          limits   = { cpu = "500m", memory = "768Mi" }
        }
      }
      distributor = {
        strategy = { rollingUpdate = { maxSurge = 1, maxUnavailable = 0 } }
        resources = {
          requests = { cpu = "20m", memory = "64Mi" }
          limits   = { cpu = "200m", memory = "128Mi" }
        }
      }
      ingester = {
        resources = {
          requests = { cpu = "100m", memory = "1Gi" }
          limits   = { cpu = "1500m", memory = "1536Mi" }
        }
      }
      memcached = {
        resources = {
          requests = { cpu = "10m", memory = "96Mi" }
          limits   = { cpu = "200m", memory = "192Mi" }
        }
      }
      metricsGenerator = {
        resources = {
          requests = { cpu = "30m", memory = "192Mi" }
          limits   = { cpu = "2", memory = "768Mi" }
        }
      }
      querier = {
        maxSurge      = 1
        rollingUpdate = { maxUnavailable = 0 }
        resources = {
          requests = { cpu = "10m", memory = "48Mi" }
          limits   = { cpu = "500m", memory = "192Mi" }
        }
      }
      queryFrontend = {
        resources = {
          requests = { cpu = "10m", memory = "32Mi" }
          limits   = { cpu = "200m", memory = "128Mi" }
        }
      }
    }),
  ]
}
