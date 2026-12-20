resource "helm_release" "cloudnative_pg" {
  name      = "cloudnative-pg"
  namespace = kubernetes_namespace_v1.cloudnative_pg.metadata[0].name

  repository = "https://cloudnative-pg.github.io/charts"
  chart      = "cloudnative-pg"
  version    = "0.30.0"

  timeout = 60

  set = [
    {
      name  = "monitoring.podMonitorEnabled"
      value = "true"
    }
  ]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      resources = {
        requests = { cpu = "30m", memory = "96Mi" }
        limits   = { cpu = "600m", memory = "384Mi" }
      }
    }),
  ]
}
