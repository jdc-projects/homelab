locals {
  n8n_db_instances = 2
}

resource "kubernetes_manifest" "n8n_db" {
  manifest = {
    apiVersion = "postgresql.cnpg.io/v1"
    kind       = "Cluster"

    metadata = {
      name      = "n8n-db"
      namespace = kubernetes_namespace.n8n.metadata[0].name

      labels = {
        "velero.io/exclude-from-backup" = "true"
      }

      annotations = {
        "cnpg.io/hibernation" = var.is_db_hibernate ? "on" : "off"
      }
    }

    spec = {
      imageName = "ghcr.io/cloudnative-pg/postgresql:16.16-standard-trixie"

      instances = local.n8n_db_instances

      monitoring = {
        enablePodMonitor = true
      }

      postgresql = {
        parameters = {
          shared_buffers = "256MB"
        }
      }

      bootstrap = {
        initdb = {
          database = "n8n"
          owner    = random_password.n8n_db_username.result
          secret = {
            name = kubernetes_secret.db_credentials.metadata[0].name
          }
        }
      }

      storage = {
        storageClass = "openebs-zfs-localpv-random"
        size         = "5Gi"

        pvcTemplate = {
          accessModes = [
            "ReadWriteOnce",
          ]
        }
      }

      backup = {
        volumeSnapshot = {
          className = "openebs-zfs-localpv"
        }
      }

      resources = {
        requests = {
          # Sized from 7-day usage (2026-12-18): request ~ p95, limit leaves
          # room for vacuum/backup bursts (500m throttled ~6% of periods).
          # Memory stays fixed around shared_buffers.
          cpu    = "75m"
          memory = "1Gi"
        }

        limits = {
          cpu    = "750m"
          memory = "1Gi"
        }
      }

      primaryUpdateStrategy = "unsupervised"
      primaryUpdateMethod   = "switchover"

      logLevel = "info"
    }
  }

  field_manager {
    force_conflicts = true
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
    "spec.postgresql.parameters",
    "spec.monitoring",
  ]

  wait {
    fields = var.is_db_hibernate ? {
      "status.phase"                                      = "Cluster in healthy state"
      "status.danglingPVC[${local.n8n_db_instances - 1}]" = "*"
      } : {
      "status.phase"                                     = "Cluster in healthy state"
      "status.readyInstances"                            = local.n8n_db_instances
      "status.healthyPVC[${local.n8n_db_instances - 1}]" = "*"
    }
  }

  lifecycle {
    prevent_destroy = true
  }
}
