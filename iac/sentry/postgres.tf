locals {
  # PgBouncer pooler service — the host the Sentry chart points at
  # (externalPostgresql.host). Uses transaction mode to match the PostHog module
  # (posthog-db-pooler), which runs Django over it with zero connection errors.
  # Session mode caused intermittent "SSL connection has been closed unexpectedly"
  # errors under the chart's CONN_MAX_AGE=0 (per-request reconnect) churn.
  pg_host = kubernetes_manifest.sentry_db_pooler.manifest.metadata.name
}

module "db" {
  source = "../modules/postgres"

  namespace = local.ns
  name      = "sentry-db"

  size = "20Gi"

  owner                   = "sentry"
  credentials_secret_name = "sentry-db-credentials"

  parameters = {
    max_connections = "300"
  }

  # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves room for
  # vacuum/backup/cleanup bursts (peak ~315m).
  resources = {
    requests = { cpu = "75m", memory = "2Gi" }
    limits   = { memory = "2Gi" }
  }
}

resource "kubernetes_manifest" "sentry_db_pooler" {
  manifest = {
    apiVersion = "postgresql.cnpg.io/v1"
    kind       = "Pooler"

    metadata = {
      name      = "sentry-db-pooler"
      namespace = local.ns
    }

    spec = {
      cluster = {
        name = module.db.name
      }

      instances = 2

      type = "rw"

      template = {
        spec = {
          containers = [{
            name = "pgbouncer"
            resources = {
              requests = { cpu = "10m", memory = "48Mi" }
              limits   = { cpu = "250m", memory = "128Mi" }
            }
          }]
        }
      }

      pgbouncer = {
        poolMode = "transaction"
        parameters = {
          max_client_conn   = "1000"
          default_pool_size = "25"
          reserve_pool_size = "5"
        }
      }
    }
  }

  field_manager {
    force_conflicts = true
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
  ]

  wait {
    fields = {
      "status.instances" = 2
    }
  }
}
