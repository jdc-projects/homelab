module "db" {
  source = "../modules/postgres"

  namespace = kubernetes_namespace_v1.grafana.metadata[0].name
  name      = "grafana-db"

  # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves room for
  # vacuum/backup bursts.
  resources = {
    requests = { cpu = "100m" }
    limits   = { cpu = "750m" }
  }

  is_hibernate = var.is_db_hibernate
}
