terraform {
  required_providers {
    helm = {
      source = "hashicorp/helm"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  # The chart names its Service <fullname>-svc.
  service_name = "rustfs-svc"
  port         = 9000

  # registry/repository:tag[@digest], which the chart takes as two values.
  image = var.image == null ? null : regex("^(?P<repository>[^/]+/[^:@]+):(?P<tag>.+)$", var.image)
}

# Root credentials, used both to run the server and by the app directly
# (single-tenant homelab -> no separate readwrite app user).
resource "random_password" "username" {
  length  = 16
  numeric = false
  special = false
  upper   = false

  # A changed default here must never rotate live credentials.
  lifecycle {
    ignore_changes = all
  }
}

resource "random_password" "password" {
  length  = 32
  special = false

  # As above.
  lifecycle {
    ignore_changes = all
  }
}

# Read by the server and the provision job. The keys are the ones the chart expects.
resource "kubernetes_secret_v1" "credentials" {
  metadata {
    # rustfs-secret is the chart's own.
    name      = "rustfs-credentials"
    namespace = var.namespace
  }

  data = {
    RUSTFS_ACCESS_KEY = random_password.username.result
    RUSTFS_SECRET_KEY = random_password.password.result
  }
}

# Separate from the chart, so removing the release can't delete it.
resource "kubernetes_persistent_volume_claim_v1" "rustfs" {
  metadata {
    name      = var.pvc_name
    namespace = var.namespace
  }

  spec {
    access_modes       = ["ReadWriteOnce"]
    storage_class_name = var.storage_class_name

    resources {
      requests = {
        storage = var.size
      }
    }
  }

  lifecycle {
    prevent_destroy = true

    ignore_changes = [spec[0].selector]
  }
}

resource "helm_release" "rustfs" {
  name      = "rustfs"
  namespace = var.namespace

  repository = "https://charts.rustfs.com/"
  chart      = "rustfs"
  version    = var.chart_version

  timeout = 300

  values = compact([
    yamlencode({
      # Keeps the Service's name fixed.
      fullnameOverride = "rustfs"

      mode = {
        # Single node, single disk.
        standalone = {
          enabled = true

          existingClaim = {
            dataClaim = kubernetes_persistent_volume_claim_v1.rustfs.metadata[0].name
          }

          # One writer on one volume, so stop-then-start either way. Unlike the
          # chart's maxUnavailable = 1, Recreate makes Helm wait for the pod.
          strategy = {
            type          = "Recreate"
            rollingUpdate = null
          }
        }

        distributed = {
          enabled = false
        }
      }

      config = {
        rustfs = {
          # Log to stdout; this also skips the chart's separate logs PVC.
          obs_log_directory = ""
          region            = "us-east-1"
          console_enable    = tostring(var.do_enable_console)
        }
      }

      secret = {
        existingSecret = kubernetes_secret_v1.credentials.metadata[0].name
      }

      # The chart doesn't restart the pod when the secret changes.
      podAnnotations = {
        "checksum/credentials" = nonsensitive(sha256(jsonencode(kubernetes_secret_v1.credentials.data)))
      }

      # The chart uses the moving tag "stable".
      image = {
        initImage = {
          tag = "1.36.1"
        }
      }

      # To expose it, put the ingress module in front of service_name.
      ingress = {
        enabled = false
      }

      resources = var.resources

      # The server never calls the Kubernetes API.
      serviceAccount = {
        automount = false
      }

      # Merged with the chart's user and group settings.
      podSecurityContext = {
        # By default every start re-checks the ownership of every file on the
        # volume before any container runs (19s for Loki's).
        fsGroupChangePolicy = "OnRootMismatch"

        seccompProfile = {
          type = "RuntimeDefault"
        }
      }

      # Every second before ready is downtime, so check early and often.
      readinessProbe = {
        initialDelaySeconds = 1
        periodSeconds       = 2
      }
    }),
    local.image == null ? "" : yamlencode({ image = { rustfs = local.image } }),
  ])
}

# Creates the buckets. Uses mc (RustFS's documented S3 client), as the rustfs
# binary has no bucket subcommands. Safe to re-run.
resource "kubernetes_job_v1" "provision" {
  count = length(var.buckets) > 0 || var.extra_provision_commands != "" ? 1 : 0

  metadata {
    name      = "rustfs-provision"
    namespace = var.namespace
  }

  spec {
    template {
      metadata {}

      spec {
        restart_policy = "Never"

        automount_service_account_token = false
        enable_service_links            = false

        security_context {
          seccomp_profile {
            type = "RuntimeDefault"
          }
        }

        container {
          image = var.mc_image
          name  = "rustfs-provision"

          command = [
            "/bin/sh",
            "-c",
            join("", concat(
              [
                <<-EOT
                  i=0
                  until mc alias set rustfs http://${local.service_name}:${local.port} "$RUSTFS_ACCESS_KEY" "$RUSTFS_SECRET_KEY"; do
                    i=$((i+1)); [ $i -ge 60 ] && echo "rustfs not ready, giving up" && exit 1
                    echo "waiting for rustfs... ($i)"; sleep 2
                  done
                EOT
              ],
              [for bucket in var.buckets : "mc mb --ignore-existing rustfs/${bucket}\n"],
              [var.extra_provision_commands],
            ))
          ]

          env {
            name = "RUSTFS_ACCESS_KEY"

            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.credentials.metadata[0].name
                key  = "RUSTFS_ACCESS_KEY"
              }
            }
          }

          env {
            name = "RUSTFS_SECRET_KEY"

            value_from {
              secret_key_ref {
                name = kubernetes_secret_v1.credentials.metadata[0].name
                key  = "RUSTFS_SECRET_KEY"
              }
            }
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

  depends_on = [helm_release.rustfs]

  # A new volume starts with no buckets.
  lifecycle {
    replace_triggered_by = [kubernetes_persistent_volume_claim_v1.rustfs]
  }
}
