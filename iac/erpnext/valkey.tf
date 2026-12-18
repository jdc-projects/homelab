resource "helm_release" "valkey" {
  name      = "valkey"
  namespace = kubernetes_namespace.erpnext.metadata[0].name

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  # 1.0.0: valkey 9.1.3 clears the perl criticals, and it is the first chart to ship
  # redis_exporter v1.88.0 (0.12.x still ships v1.79.0, CVE-2025-68121).
  # It also moves the config to a memory-backed emptyDir and uses Recreate,
  # which is fine for a single-replica cache with no persistent data.
  version = "1.0.0"

  timeout = 300

  set = [
    # Sized from usage: request ~ 7-day p95, limit ~ 1.5x the 30-day peak
    # (memory limit floored at 256Mi so the store has room to grow).
    { name = "resources.requests.cpu", value = "50m" },
    { name = "resources.requests.memory", value = "32Mi" },
    { name = "resources.limits.cpu", value = "200m" },
    { name = "resources.limits.memory", value = "384Mi" },
    { name = "initResources.requests.cpu", value = "10m" },
    { name = "initResources.requests.memory", value = "32Mi" },
    { name = "initResources.limits.cpu", value = "500m" },
    { name = "initResources.limits.memory", value = "256Mi" },
  ]
}
