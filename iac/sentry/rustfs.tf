locals {
  rustfs_svc = "rustfs-svc"
}

# Backed up by velero: RustFS holds Sentry's file store (source maps, debug
# files, attachments, avatars), which nothing regenerates after a restore.
# Replaced the unbacked "rustfs" PVC (bulk-no-backup) while the bucket was
# still empty; a storage class can't change in place.
resource "kubernetes_persistent_volume_claim" "rustfs_data" {
  metadata {
    name      = "rustfs-data"
    namespace = local.ns
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "openebs-zfs-localpv-bulk"

    resources {
      requests = {
        storage = "20Gi"
      }
    }
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [spec[0].selector]
  }
}

resource "helm_release" "rustfs" {
  name       = "rustfs"
  repository = "https://charts.rustfs.com/"
  chart      = "rustfs"
  version    = local.rustfs_chart_version

  namespace = local.ns

  timeout = 300

  set = [
    { name = "fullnameOverride", value = "rustfs" },
    { name = "mode.standalone.enabled", value = "true" },
    { name = "mode.distributed.enabled", value = "false" },
    { name = "mode.standalone.existingClaim.dataClaim", value = kubernetes_persistent_volume_claim.rustfs_data.metadata[0].name },
    { name = "config.rustfs.obs_log_directory", value = "" },
    { name = "config.rustfs.region", value = "us-east-1" },
    { name = "ingress.enabled", value = "false" },
    # Requests ~ 7-day p95; the 2-core limit stays for ingest bursts, memory
    # limit ~ 1.5x the 30-day peak.
    { name = "resources.requests.cpu", value = "10m" },
    { name = "resources.requests.memory", value = "32Mi" },
    { name = "resources.limits.cpu", value = "2000m" },
    { name = "resources.limits.memory", value = "512Mi" },
  ]

  values = [
    yamlencode({
      mode = {
        standalone = {
          # One writer on one volume, so stop-then-start either way. Unlike the
          # chart's maxUnavailable = 1, Recreate makes Helm wait for the pod.
          strategy = {
            type          = "Recreate"
            rollingUpdate = null
          }
        }
      }

      # By default every start re-checks the ownership of every file on the
      # volume before any container runs (19s for Loki's).
      podSecurityContext = {
        fsGroupChangePolicy = "OnRootMismatch"
      }

      # Every second before ready is downtime, so check early and often.
      readinessProbe = {
        initialDelaySeconds = 1
        periodSeconds       = 2
      }
    }),
  ]

  set_sensitive = [
    { name = "secret.rustfs.access_key", value = random_password.rustfs_username.result },
    { name = "secret.rustfs.secret_key", value = random_password.rustfs_password.result },
  ]
}
