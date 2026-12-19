locals {
  # Velero skips anything with this label. The nightly backup copies only the
  # backup volume; the MariaDB, its volumes and everything the operators make
  # for it are recreated from Tofu and rebuilt from that volume.
  velero_exclude = { "velero.io/exclude-from-backup" = "true" }
}

resource "kubernetes_persistent_volume_claim_v1" "backup" {
  metadata {
    name      = "${var.name}-nightly-backup"
    namespace = var.namespace
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.backup_storage_class_name

    resources {
      requests = {
        storage = coalesce(var.backup_size, var.size)
      }
    }
  }

  wait_until_bound = false

  lifecycle {
    ignore_changes = [spec[0].selector]
  }
}

# Runs only when .github/workflows/nightly-backup.yml asks for it (via
# spec.schedule.onDemand, see utils/mariadb-nightly-backup.sh), just before the
# velero backup starts.
resource "kubernetes_manifest" "backup" {
  manifest = {
    apiVersion = "k8s.mariadb.com/v1alpha1"
    kind       = "PhysicalBackup"

    metadata = {
      name      = "${var.name}-nightly"
      namespace = var.namespace

      labels = merge(local.velero_exclude, {
        "homelab.jdc/nightly-backup" = "true"
      })
    }

    spec = {
      mariaDbRef = {
        name = var.name
      }

      # Excludes the backup Jobs too. Restored, a Job runs again, and its
      # cleanup of old backups could delete the one being restored from.
      inheritMetadata = {
        labels = local.velero_exclude
      }

      # No cron, so it never runs on its own. Not suspended, though: a suspended
      # one also ignores onDemand.
      schedule = {
        suspend   = false
        immediate = false
      }

      target       = "PreferReplica"
      maxRetention = var.backup_max_retention

      storage = {
        volume = {
          persistentVolumeClaim = {
            claimName = kubernetes_persistent_volume_claim_v1.backup.metadata[0].name
          }
        }
      }
    }
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
    "spec.schedule.onDemand",
  ]
}
