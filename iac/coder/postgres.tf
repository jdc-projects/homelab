module "db" {
  source = "../modules/postgres"

  namespace = kubernetes_namespace_v1.coder.metadata[0].name
  name      = "coder-db"

  size = "10Gi"

  # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves room for
  # short multi-process bursts (750m still throttled ~2%).
  resources = {
    requests = { cpu = "60m" }
    limits   = { cpu = "2" }
  }

  is_hibernate = var.is_db_hibernate
}
