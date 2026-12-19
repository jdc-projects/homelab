locals {
  # The chart requires a name for both whenever object storage is used; nothing
  # writes rules here, but the ruler is part of the monolithic target.
  loki_rustfs_bucket_chunks = "loki-chunks"
  loki_rustfs_bucket_ruler  = "loki-ruler"
}

# Object storage for Loki (loki.tf): its own RustFS instance, as iac/tempo has.
# The Loki chart's bundled MinIO is gone (it was dropped in 20.0.0 of the
# community chart), so the store is brought separately. Cluster-internal only,
# so there is no Ingress. The buckets are created by
# kubernetes_job.loki_rustfs_provision, which completes before the Loki release
# is applied, so Loki never starts against a missing bucket.
resource "kubernetes_persistent_volume_claim" "loki_rustfs" {
  metadata {
    name      = "rustfs"
    namespace = kubernetes_namespace.loki.metadata[0].name
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = "openebs-zfs-localpv-random-no-backup"

    resources {
      requests = {
        storage = "50Gi"
      }
    }
  }

  lifecycle {
    prevent_destroy = true

    ignore_changes = [spec[0].selector]
  }
}

resource "helm_release" "loki_rustfs" {
  name = "rustfs"

  repository = "https://charts.rustfs.com/"
  chart      = "rustfs"
  version    = "1.0.7"

  namespace = kubernetes_namespace.loki.metadata[0].name

  timeout = 300

  set = [
    # Pin the fullname so the chart's Service name is deterministic: the chart
    # names its main Service <fullname>-svc, referenced by the provision job
    # and by Loki's S3 endpoint.
    {
      name  = "fullnameOverride"
      value = "rustfs"
    },
    {
      name  = "mode.standalone.enabled"
      value = "true"
    },
    {
      name  = "mode.distributed.enabled"
      value = "false"
    },
    {
      name  = "mode.standalone.existingClaim.dataClaim"
      value = kubernetes_persistent_volume_claim.loki_rustfs.metadata[0].name
    },
    # Send logs to stdout; this also skips the chart's separate logs PVC.
    {
      name  = "config.rustfs.obs_log_directory"
      value = ""
    },
    {
      name  = "config.rustfs.region"
      value = "us-east-1"
    },
    {
      name  = "ingress.enabled"
      value = "false"
    },
    # Same CPU limit as the tempo and sentry RustFS instances: ingest flushes
    # in bursts, so the limit is high while the request stays at the observed
    # p95. Memory from the 7-day p95 / 30-day peak (~86Mi).
    {
      name  = "resources.requests.cpu"
      value = "100m"
    },
    {
      name  = "resources.requests.memory"
      value = "96Mi"
    },
    {
      name  = "resources.limits.cpu"
      value = "2000m"
    },
    {
      name  = "resources.limits.memory"
      value = "192Mi"
    },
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
    {
      name  = "secret.rustfs.access_key"
      value = random_password.loki_rustfs_root_username.result
    },
    {
      name  = "secret.rustfs.secret_key"
      value = random_password.loki_rustfs_root_password.result
    },
  ]
}

# One-shot provisioning: creates the two buckets before the Loki release is
# applied. Uses mc (RustFS's documented S3 client) since the rustfs binary has
# no bucket subcommands. Idempotent: alias set overwrites and mb uses
# --ignore-existing, so safe to re-run. Mirrors iac/tempo/rustfs-provision.tf.
resource "kubernetes_job" "loki_rustfs_provision" {
  metadata {
    name      = "rustfs-provision"
    namespace = kubernetes_namespace.loki.metadata[0].name
  }

  spec {
    template {
      metadata {}

      spec {
        restart_policy = "Never"

        container {
          image = "minio/mc:RELEASE.2025-08-13T08-35-41Z"
          name  = "rustfs-provision"

          command = [
            "/bin/sh",
            "-c",
            <<-EOT
              i=0
              until mc alias set rustfs http://rustfs-svc:9000 "$RUSTFS_ACCESS_KEY" "$RUSTFS_SECRET_KEY"; do
                i=$((i+1)); [ $i -ge 60 ] && echo "rustfs not ready, giving up" && exit 1
                echo "waiting for rustfs... ($i)"; sleep 2
              done
              mc mb --ignore-existing rustfs/${local.loki_rustfs_bucket_chunks}
              mc mb --ignore-existing rustfs/${local.loki_rustfs_bucket_ruler}
            EOT
          ]

          env {
            name  = "RUSTFS_ACCESS_KEY"
            value = random_password.loki_rustfs_root_username.result
          }

          env {
            name  = "RUSTFS_SECRET_KEY"
            value = random_password.loki_rustfs_root_password.result
          }
        }
      }
    }

    backoff_limit = 0
  }

  wait_for_completion = true

  timeouts {
    create = "5m"
    update = "5m"
  }

  depends_on = [helm_release.loki_rustfs]
}
