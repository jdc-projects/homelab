# Keeps queued jobs and sessions across restarts. Separate from the chart so
# removing the release can't delete it. No-backup class: nothing here is worth
# restoring, and it wasn't backed up before either.
resource "kubernetes_persistent_volume_claim" "valkey_data" {
  metadata {
    name      = "valkey-data"
    namespace = kubernetes_namespace.outline.metadata[0].name
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = "2Gi"
      }
    }

    storage_class_name = "openebs-zfs-localpv-random-no-backup"
  }
}

resource "helm_release" "valkey" {
  name      = "valkey"
  namespace = kubernetes_namespace.outline.metadata[0].name

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  # 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first chart to ship
  # redis_exporter v1.88.0 (0.12.x still ships v1.79.0, CVE-2025-68121).
  # It also moves the config to a memory-backed emptyDir and uses Recreate,
  # which a single writer on one volume needs anyway.
  version = "1.0.0"

  timeout = 300

  postrender = {
    binary_path = "${path.module}/../modules/valkey/postrender.sh"
    # Ignored by the script: without the hash an edit to it would never be
    # rolled out.
    args = [filesha256("${path.module}/../modules/valkey/postrender.sh")]
  }

  set = [
    # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak (memory
    # limit floored at 256Mi so the store has room to grow before OOM).
    { name = "resources.requests.cpu", value = "50m" },
    { name = "resources.requests.memory", value = "32Mi" },
    { name = "resources.limits.cpu", value = "1500m" },
    { name = "resources.limits.memory", value = "256Mi" },
    { name = "initResources.requests.cpu", value = "10m" },
    { name = "initResources.requests.memory", value = "32Mi" },
    { name = "initResources.limits.cpu", value = "500m" },
    { name = "initResources.limits.memory", value = "256Mi" },
    { name = "metrics.exporter.resources.requests.cpu", value = "10m" },
    { name = "metrics.exporter.resources.requests.memory", value = "16Mi" },
    { name = "metrics.exporter.resources.limits.cpu", value = "2" },
    { name = "metrics.exporter.resources.limits.memory", value = "128Mi" },
    { name = "metrics.enabled", value = "true" },
    { name = "metrics.serviceMonitor.enabled", value = "true" },
    # Recreate means every second before ready is downtime, so poll fast while
    # starting (the chart default is every 10s).
    { name = "startupProbe.periodSeconds", value = "1" },
    { name = "startupProbe.failureThreshold", value = "60" },
    { name = "readinessProbe.periodSeconds", value = "5" },
    { name = "persistence.enabled", value = "true" },
    { name = "persistence.existingClaim", value = kubernetes_persistent_volume_claim.valkey_data.metadata[0].name },
  ]

  # Snapshot within 60s of a change (the default can wait an hour); a clean
  # shutdown always saves. Now that data outlives a restart, an OOM kill would
  # reload the same data and loop, so stop short of the memory limit and evict
  # only keys that have a TTL (queued jobs don't).
  values = [
    yamlencode({
      extraConfig = "save 60 1\nmaxmemory 192mb\nmaxmemory-policy volatile-lru\n"
    }),
  ]
}
