# Loki, on the community chart (grafana-community/helm-charts). This ran on
# the chart of the same name from grafana/helm-charts until its 7.0.0; the
# community one dropped the bundled MinIO in 20.0.0 (it had refused to render
# with it since 14.0.0) and validates values against a schema, so none of the
# old values carry over. Chunks go to Loki's own RustFS instance
# (loki-rustfs.tf), as in iac/tempo. Nothing was carried across from MinIO: the
# store starts empty, and the old data stays on the MinIO PVC until that is
# deleted.
#
# Monolithic rather than SimpleScalable: the chart's notes say SimpleScalable
# "is still supported but will be removed in Loki 4.0.0", and one pod running
# every component is what this was anyway (1 read, 1 write, 1 backend).
#
# What must not change: the gateway. Alloy (alloy.tf) pushes to
# http://loki-gateway/loki/api/v1/push and Grafana's datasource reads
# http://loki-gateway.loki (grafana-datasource.tf), both with the basic-auth
# credentials from random_password.loki_gateway_*.
resource "helm_release" "loki" {
  name = "loki"

  repository = "https://grafana-community.github.io/helm-charts"
  chart      = "loki"
  version    = "21.6.6"

  namespace = kubernetes_namespace.loki.metadata[0].name

  timeout = 600

  values = [
    <<-EOF
    deploymentMode: Monolithic

    read:
      replicas: 0
    write:
      replicas: 0
    backend:
      replicas: 0

    loki:
      auth_enabled: false
      commonConfig:
        replication_factor: 1
      schemaConfig:
        configs:
          - from: "2024-04-01"
            object_store: s3
            store: tsdb
            schema: v13
            index:
              prefix: index_
              period: 24h
      limits_config:
        # Has to be true for Alloy's structured_metadata stage (alloy.tf) to
        # store, and make queryable, the traceId (LogQL `| traceId="..."`).
        # Defaults to false in Loki 3.x; v13/tsdb supports it. Helm deep-merges
        # this map over the chart's default limits_config (reject_old_samples,
        # query_timeout, volume_enabled, ...), so those are preserved.
        allow_structured_metadata: true
        # Time-based retention, applied by the compactor. At the ~0.94 GiB/day
        # of chunks this produced before, 30 days is a steady state of ~28 GiB
        # under the 50Gi RustFS PVC.
        retention_period: 720h
        max_query_lookback: 720h
      compactor:
        retention_enabled: true
        # Keep the compactor's delete-request bookkeeping in the object store,
        # not on the Loki pod's local disk.
        delete_request_store: s3
      storage:
        type: s3
        bucketNames:
          chunks: "${local.loki_rustfs_bucket_chunks}"
          ruler: "${local.loki_rustfs_bucket_ruler}"
        s3:
          endpoint: http://rustfs-svc:9000
          region: us-east-1
          insecure: true
          s3ForcePathStyle: true

    # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak. The memcached
    # caches keep the chart's memory sizing (allocatedMemory x 1.2): memcached
    # grows until the cache is full, so the 7-day p95 under-reads it.
    singleBinary:
      replicas: 1
      resources:
        requests: { cpu: 100m, memory: 512Mi }
        limits: { cpu: 2500m, memory: 768Mi }
      # null removes the chart's required anti-affinity: this is a one-node
      # cluster, so a pod that refuses to sit beside its own scheduler never
      # schedules. The schema rejects the "" the old chart took.
      affinity: null
      persistence:
        enabled: true
        size: 20Gi
        storageClass: openebs-zfs-localpv-random-no-backup

    sidecar:
      resources:
        requests: { cpu: 10m, memory: 96Mi }
        limits: { cpu: 400m, memory: 192Mi }

    chunksCache:
      resources:
        requests: { cpu: 10m, memory: 9830Mi }
        limits: { cpu: 200m, memory: 9830Mi }

    resultsCache:
      resources:
        requests: { cpu: 10m, memory: 1229Mi }
        limits: { cpu: 200m, memory: 1229Mi }

    memcachedExporter:
      resources:
        requests: { cpu: 25m, memory: 16Mi }
        limits: { cpu: "2", memory: 128Mi }

    lokiCanary:
      resources:
        requests: { cpu: 10m, memory: 32Mi }
        limits: { cpu: 200m, memory: 128Mi }

    gateway:
      # nginx here sits at ~0.5 core (p95): basic auth is checked on every
      # push. Limit ~ 1.5x the 30-day peak.
      resources:
        requests: { cpu: 500m, memory: 16Mi }
        limits: { cpu: "2", memory: 128Mi }
      # Unset in the chart.
      livenessProbe:
        tcpSocket: { port: http }
        initialDelaySeconds: 15
        periodSeconds: 10
        failureThreshold: 6
      lifecycle:
        preStop:
          sleep: { seconds: 5 }
      basicAuth:
        enabled: true
      affinity: null
      # The chart adds an access-log exporter sidecar (jkroepke/
      # access-log-exporter) to the gateway by default. Nothing else in the
      # cluster runs that image, and nothing reads those metrics, so it is off.
      metrics:
        enabled: false
      ingress:
        enabled: false

    test:
      enabled: false

    monitoring:
      serviceMonitor:
        enabled: true
    EOF
  ]

  set_sensitive = [
    {
      name  = "gateway.basicAuth.username"
      value = random_password.loki_gateway_username.result
    },
    {
      name  = "gateway.basicAuth.password"
      value = random_password.loki_gateway_password.result
    },
    {
      name  = "loki.storage.s3.accessKeyId"
      value = random_password.loki_rustfs_root_username.result
    },
    {
      name  = "loki.storage.s3.secretAccessKey"
      value = random_password.loki_rustfs_root_password.result
    },
    # The chart gives the canary credentials only when loki.auth_enabled is
    # true. It is false here and the gateway's basic auth is what stands in
    # front of Loki, so without these the canary's every push is rejected with
    # a 401 and the alert it exists to raise would be meaningless.
    {
      name  = "lokiCanary.extraArgs[0]"
      value = "-user=${random_password.loki_gateway_username.result}"
    },
    {
      name  = "lokiCanary.extraArgs[1]"
      value = "-pass=${random_password.loki_gateway_password.result}"
    },
  ]

  depends_on = [kubernetes_job.loki_rustfs_provision]
}
