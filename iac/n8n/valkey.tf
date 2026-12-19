# Holds queued jobs and sessions.
module "valkey" {
  source = "../modules/valkey"

  namespace = kubernetes_namespace_v1.n8n.metadata[0].name

  # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak.
  resources = {
    requests = { cpu = "40m" }
    limits   = { cpu = "2" }
  }
}
