module "valkey" {
  source = "../modules/valkey"

  namespace = kubernetes_namespace_v1.outline.metadata[0].name

  # A job queue, which must not lose keys.
  maxmemory_policy = "noeviction"

  # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak.
  resources = {
    requests = { cpu = "50m" }
    limits   = { cpu = "1500m" }
  }

  metrics_resources = {
    limits = { cpu = "2" }
  }
}
