output "bootstrap_from" {
  description = "Set as the MariaDB's spec.bootstrapFrom. A newly created MariaDB is then restored from the latest backup on the volume; an existing one is unaffected."
  value = {
    backupContentType = "Physical"

    volume = {
      persistentVolumeClaim = {
        claimName = kubernetes_persistent_volume_claim.backup.metadata[0].name
      }
    }
  }
}

output "inherit_metadata" {
  description = "Set as the MariaDB's spec.inheritMetadata, so velero skips the StatefulSet, Pods and the rest the operator creates."
  value = {
    labels = local.velero_exclude
  }
}

output "storage" {
  description = "Set as the MariaDB's spec.storage, so velero skips the data volumes."
  # Complete on purpose: given a template without the size or class, the
  # operator replaces it with its own and drops the label.
  value = {
    size             = var.data_size
    storageClassName = var.data_storage_class_name

    volumeClaimTemplate = {
      accessModes      = ["ReadWriteOnce"]
      storageClassName = var.data_storage_class_name

      resources = {
        requests = {
          storage = var.data_size
        }
      }

      metadata = {
        labels = local.velero_exclude
      }
    }
  }
}

output "labels" {
  description = "Set as the MariaDB CR's own metadata.labels, so velero skips the CR."
  value       = local.velero_exclude
}
