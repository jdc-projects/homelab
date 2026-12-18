locals {
  mariadb_replicas = 2
}

# Backs the database up online for the nightly backup, so it stays up. A
# recreated MariaDB rebuilds itself from the latest of these backups. Moved
# onto this on 2026-12-17: restoring a velero backup from before then needs
# the steps in iac/modules/README.md.
module "erpnext_db_nightly_backup" {
  source = "../modules/mariadb-nightly-backup"

  namespace    = kubernetes_namespace.erpnext.metadata[0].name
  mariadb_name = "erpnext-db"
  data_size    = "10Gi"
  backup_size  = "2Gi"
}

resource "kubernetes_manifest" "erpnext_db_recovery_template" {
  manifest = {
    apiVersion = "k8s.mariadb.com/v1alpha1"
    kind       = "PhysicalBackup"

    metadata = {
      name      = "erpnext-db-recovery-template"
      namespace = kubernetes_namespace.erpnext.metadata[0].name
    }

    spec = {
      mariaDbRef = {
        name      = "erpnext-db"
        waitForIt = false
      }

      schedule = {
        suspend = true
      }

      target = "PreferReplica"

      storage = {
        volumeSnapshot = {
          volumeSnapshotClassName = "openebs-zfs-localpv"
        }
      }
    }
  }
}

resource "kubernetes_manifest" "erpnext_db" {
  manifest = {
    apiVersion = "k8s.mariadb.com/v1alpha1"
    kind       = "MariaDB"

    metadata = {
      name      = "erpnext-db"
      namespace = kubernetes_namespace.erpnext.metadata[0].name

      labels = module.erpnext_db_nightly_backup.labels
    }

    spec = {
      image = "mariadb:12.3.2"

      bootstrapFrom   = module.erpnext_db_nightly_backup.bootstrap_from
      inheritMetadata = module.erpnext_db_nightly_backup.inherit_metadata

      replicas = local.mariadb_replicas

      rootPasswordSecretKeyRef = {
        name = kubernetes_secret.mariadb_root_password.metadata[0].name
        key  = "password"
      }

      storage = module.erpnext_db_nightly_backup.storage

      # From observed usage: requests ~ 7-day p95, limits ~ 1.5x the 30-day
      # peak; the database itself gets a 1-core / 1Gi floor for headroom.
      resources = {
        requests = { cpu = "10m", memory = "256Mi" }
        limits   = { cpu = "1", memory = "1Gi" }
      }

      replication = {
        enabled = true

        agent = {
          resources = {
            requests = { cpu = "10m", memory = "32Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }

        initContainer = {
          resources = {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }

        replica = {
          bootstrapFrom = {
            physicalBackupTemplateRef = {
              name = "erpnext-db-recovery-template"
            }
          }

          recovery = {
            enabled                = true
            errorDurationThreshold = "5m"
          }
        }
      }

      # Spell the block out as the API defaults it, so the exporter image can be
      # pinned: with `spec.metrics` listed as a computed field the provider
      # treated the whole block as server-owned and never applied changes to
      # it. mariadb-operator (26.6.0 and 26.10.2 alike) still defaults to
      # prom/mysqld-exporter v0.15.1, which carries CVE-2025-68121 and
      # CVE-2024-24790; v0.21.0 has neither and still accepts the
      # --config.my-cnf flag the operator passes.
      metrics = {
        enabled = true

        exporter = {
          image = "prom/mysqld-exporter:v0.21.0"
          port  = 9104

          resources = {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }

        username = "erpnext-db-metrics"

        passwordSecretKeyRef = {
          name     = kubernetes_secret.mariadb_metrics_password.metadata[0].name
          key      = "password"
          generate = false
        }
      }

      suspend = false
    }
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
    "spec.suspend",
  ]

  field_manager {
    force_conflicts = true
  }

  lifecycle {
    prevent_destroy = true
  }

  wait {
    fields = {
      "status.currentPrimary" = "*"
      "status.replicas"       = local.mariadb_replicas
    }
  }

  depends_on = [kubernetes_manifest.erpnext_db_recovery_template]
}
