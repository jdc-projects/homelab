locals {
  rustfs_bucket_name = "tempo-traces"
}

# Inline RustFS instance (per-service convention, matching iac/outline
# and iac/posthog). Tempo is cluster-internal, so unlike Outline there is
# no Ingress and the bucket needs no anonymous/CORS setup. The bucket is
# created by kubernetes_job.rustfs_provision (see rustfs-provision.tf), which
# completes before helm_release.tempo installs - so Tempo always starts against
# an existing bucket (no bundled-MinIO-style post-install-hook deadlock).
resource "helm_release" "rustfs" {
  name = "rustfs"

  repository = "https://charts.rustfs.com/"
  chart      = "rustfs"
  # 1.0.7 ships rustfs 1.0.7, which clears brotli CVE-2026-111497; renders
  # the same objects as 0.9.0 apart from the image.
  version = "1.0.7"

  namespace = kubernetes_namespace.tempo.metadata[0].name

  timeout = 300

  set = [
    # Pin the fullname so the chart's Service name is deterministic: the chart
    # names its main Service <fullname>-svc, referenced by the provision job
    # and by Tempo's S3 endpoint.
    {
      name  = "fullnameOverride"
      value = "rustfs"
    },
    # Standalone single-node, single-disk.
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
      value = kubernetes_persistent_volume_claim.rustfs.metadata[0].name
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
    # No Ingress - Tempo talks to RustFS over in-cluster DNS.
    {
      name  = "ingress.enabled"
      value = "false"
    },
    # Tempo ingesters batch-flush trace blocks to RustFS, producing short CPU
    # bursts well above the ~70m average. 500m clipped them (~40% CFS
    # throttle), 1000m still throttled ~37% (CPUThrottlingHigh); 2000m matches
    # the posthog/sentry bursty-ingest rustfs limit. Requests are the 7-day
    # p95; the memory limit is ~1.5x the 30-day peak.
    {
      name  = "resources.requests.cpu"
      value = "20m"
    },
    {
      name  = "resources.requests.memory"
      value = "64Mi"
    },
    {
      name  = "resources.limits.cpu"
      value = "2000m"
    },
    {
      name  = "resources.limits.memory"
      value = "768Mi"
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
      value = random_password.rustfs_root_username.result
    },
    {
      name  = "secret.rustfs.secret_key"
      value = random_password.rustfs_root_password.result
    },
  ]
}
