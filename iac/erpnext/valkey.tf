# Frappe's cache and job queue.
module "valkey" {
  source = "../modules/valkey"

  namespace = kubernetes_namespace_v1.erpnext.metadata[0].name

  # Sized from 7-day usage: request ~ p95, limit ~ 1.5x peak.
  resources = {
    requests = { cpu = "50m" }
    limits   = { cpu = "2", memory = "384Mi" }
  }
}
