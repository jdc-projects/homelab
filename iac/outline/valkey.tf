resource "helm_release" "valkey" {
  name      = "valkey"
  namespace = kubernetes_namespace.outline.metadata[0].name

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  # 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first chart to ship
  # redis_exporter v1.88.0 (0.12.x still ships v1.79.0, CVE-2025-68121).
  # It also moves the config to a memory-backed emptyDir and uses Recreate,
  # which is fine for a single-replica cache with no persistent data.
  version = "1.0.0"

  timeout = 300

  set = [
    { name = "metrics.enabled", value = "true" },
    { name = "metrics.serviceMonitor.enabled", value = "true" },
  ]
}
