# Backing Valkey for Cap's state (site keys, config, challenges, sessions,
# metrics, the RSW modulus). There is no shared/central Valkey in the cluster
# (iac/valkey-operator is a placeholder); every consumer runs its own release
# from the valkey.io Helm chart. Unlike outline/n8n, which use Valkey as an
# ephemeral cache, Cap uses it as its PRIMARY data store, so persistence is on.
#
# The PVC is declared separately from the chart (the repo's existingClaim
# pattern, mirroring iac/outline/rustfs.tf etc.) so that destroying the
# helm_release can never delete the data - its lifecycle is owned by tofu.
resource "kubernetes_persistent_volume_claim" "valkey_data" {
  metadata {
    name      = "valkey-data"
    namespace = kubernetes_namespace.cap.metadata[0].name
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = "2Gi"
      }
    }

    storage_class_name = "openebs-zfs-localpv-random"
  }
}

resource "helm_release" "valkey" {
  name      = "valkey"
  namespace = kubernetes_namespace.cap.metadata[0].name

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  # 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first chart to ship
  # redis_exporter v1.88.0 (0.12.x still ships v1.79.0, CVE-2025-68121).
  # It also moves the config to a memory-backed emptyDir and uses Recreate,
  # which is fine for a single-replica cache with no persistent data.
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
    { name = "resources.limits.cpu", value = "2" },
    { name = "resources.limits.memory", value = "256Mi" },
    { name = "initResources.requests.cpu", value = "10m" },
    { name = "initResources.requests.memory", value = "32Mi" },
    { name = "initResources.limits.cpu", value = "500m" },
    { name = "initResources.limits.memory", value = "256Mi" },
    { name = "metrics.exporter.resources.requests.cpu", value = "10m" },
    { name = "metrics.exporter.resources.requests.memory", value = "16Mi" },
    { name = "metrics.exporter.resources.limits.cpu", value = "1" },
    { name = "metrics.exporter.resources.limits.memory", value = "128Mi" },
    { name = "metrics.enabled", value = "true" },
    { name = "metrics.serviceMonitor.enabled", value = "true" },
    # Mount the separately-declared PVC (existingClaim). size/storageClass are
    # omitted - the chart only provisions its own PVC when they are set and
    # existingClaim is empty. Chart 1.0 renamed these from dataStorage.* and
    # refuses to render while the old keys are set (UPGRADE.md); the volume is
    # still `valkey-data` at /data, so the existing PVC keeps its data.
    { name = "persistence.enabled", value = "true" },
    { name = "persistence.existingClaim", value = kubernetes_persistent_volume_claim.valkey_data.metadata[0].name },
    # Recreate means every second before ready is downtime, so poll fast while
    # starting (the chart default is every 10s).
    { name = "startupProbe.periodSeconds", value = "1" },
    { name = "startupProbe.failureThreshold", value = "60" },
    { name = "readinessProbe.periodSeconds", value = "5" },
  ]

  # Appended to the chart's base conf (which always emits dir /data / port /
  # bind), so it is safe to add only the persistence directives here. save 60 1
  # snapshots within 60s of any change (Valkey's built-in default is up to 1h -
  # too lax for a low-write CAPTCHA); noeviction matches the upstream
  # quickstart. `extraConfig` is the 1.0 name for 0.x's `valkeyConfig`. Passed
  # via values, not set, because the value contains newlines that helm's --set
  # cannot express.
  values = [
    yamlencode({
      extraConfig = "save 60 1\nmaxmemory-policy noeviction\n"
    }),
  ]
}
