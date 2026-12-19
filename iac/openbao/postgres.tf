# OpenBao's durable storage: the postgresql storage backend (production-ready
# since OpenBao 2.x, HA-capable as of 2.7.0). OpenBao's own docs recommend
# PostgreSQL as the easier-to-operate backend vs Raft, and it keeps this
# module on the standard per-service CNPG pattern (backups via volumeSnapshot,
# velero excluded, participates in the hibernation workflow like every other
# DB — OpenBao simply can't serve while its DB is asleep, same trade-off as
# every other app here).
module "db" {
  source = "../modules/postgres"

  namespace = kubernetes_namespace_v1.openbao.metadata[0].name
  name      = "openbao-db"

  # Read by the OpenBao server pod (BAO_PG_CONNECTION_URL, injected via the chart's
  # server.extraSecretEnvironmentVars). The host is spelled out because module.db.host
  # depends on this secret.
  extra_secret_data = {
    connection-url = "postgres://${module.db.username}:${module.db.password}@openbao-db-rw:5432/openbao"
  }

  # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves room for
  # vacuum/backup bursts (500m throttled ~6% of periods).
  resources = {
    requests = { cpu = "50m" }
    limits   = { cpu = "1500m" }
  }

  is_hibernate = var.is_db_hibernate
}
