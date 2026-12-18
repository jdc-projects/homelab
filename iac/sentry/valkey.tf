# Dedicated Valkey cache for Sentry.
#
# NOTE: deployed unauthenticated, matching the PostHog module's pattern. The
# valkey.io helm chart uses ACL-based auth (auth.aclUsers), not a simple
# auth.password field; wiring that correctly is deferred to a hardening pass.
# The instance lives in its own namespace behind a dedicated Service, so the
# unauthenticated posture matches the rest of the cluster's caches.
resource "helm_release" "valkey" {
  name      = "valkey"
  namespace = local.ns

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  version    = local.valkey_chart_version

  timeout = 300

  set = [
    # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak (memory
    # limit floored at 256Mi so the store has room to grow before OOM).
    { name = "resources.requests.cpu", value = "50m" },
    { name = "resources.requests.memory", value = "32Mi" },
    { name = "resources.limits.cpu", value = "500m" },
    { name = "resources.limits.memory", value = "256Mi" },
    { name = "initResources.requests.cpu", value = "10m" },
    { name = "initResources.requests.memory", value = "32Mi" },
    { name = "initResources.limits.cpu", value = "500m" },
    { name = "initResources.limits.memory", value = "256Mi" },
    { name = "metrics.exporter.resources.requests.cpu", value = "10m" },
    { name = "metrics.exporter.resources.requests.memory", value = "16Mi" },
    { name = "metrics.exporter.resources.limits.cpu", value = "200m" },
    { name = "metrics.exporter.resources.limits.memory", value = "128Mi" },
    { name = "metrics.enabled", value = "true" },
    { name = "metrics.serviceMonitor.enabled", value = "true" },
  ]
}
