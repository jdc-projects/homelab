resource "kubernetes_persistent_volume_claim_v1" "openldap" {
  metadata {
    name      = "openldap"
    namespace = kubernetes_namespace_v1.openldap.metadata[0].name
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "openebs-zfs-localpv-random"

    resources {
      requests = {
        storage = "5Gi"
      }
    }
  }

  lifecycle {
    prevent_destroy = true

    ignore_changes = [spec[0].selector]
  }
}
