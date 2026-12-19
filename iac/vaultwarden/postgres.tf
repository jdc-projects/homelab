module "db" {
  source = "../modules/postgres"

  namespace = kubernetes_namespace_v1.vaultwarden.metadata[0].name
  name      = "vaultwarden-db"

  # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves room for
  # vacuum/backup bursts (500m throttled ~6% of periods).
  resources = {
    requests = { cpu = "50m" }
    limits   = { cpu = "2" }
  }

  is_hibernate = var.is_db_hibernate
}
