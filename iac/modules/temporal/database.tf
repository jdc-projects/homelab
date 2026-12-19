module "db" {
  source = "../postgres"

  namespace = var.namespace
  name      = "${var.name_prefix}-db"

  database                = "temporal"
  owner                   = "temporal"
  credentials_secret_name = "${var.name_prefix}-db-credentials"

  instances    = var.db_instances
  image        = var.db_image
  is_hibernate = var.is_db_hibernate
}

# For deployments that predate the shared postgres module.
moved {
  from = kubernetes_manifest.temporal_db
  to   = module.db.kubernetes_manifest.cluster
}

moved {
  from = random_password.temporal_db_password
  to   = module.db.random_password.password[0]
}

moved {
  from = kubernetes_secret_v1.temporal_db_credentials
  to   = module.db.kubernetes_secret_v1.credentials[0]
}

# Without OpenSearch, Temporal keeps its visibility data in a second database.
# Its own user can't create databases, so do it here (and set SKIP_DB_CREATE in
# temporal.tf).
resource "kubernetes_manifest" "temporal_visibility_db" {
  count = var.es_host == null ? 1 : 0

  manifest = {
    apiVersion = "postgresql.cnpg.io/v1"
    kind       = "Database"

    metadata = {
      name      = "${var.name_prefix}-visibility"
      namespace = var.namespace
    }

    spec = {
      name  = "temporal_visibility"
      owner = "temporal"

      cluster = {
        name = module.db.name
      }
    }
  }

  wait {
    fields = {
      "status.applied" = "true"
    }
  }
}
