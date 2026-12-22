locals {
  actions_cache_name = "actions-cache"
  actions_cache_port = 3000

  # What the runners use as ACTIONS_RESULTS_URL (scale-set.tf), and what the
  # server hands back as the base of its upload/download URLs. The trailing
  # slash is required on the runner side: without it cache steps warn and skip.
  actions_cache_url = "http://${local.actions_cache_name}.${kubernetes_namespace_v1.github_org_runners.metadata[0].name}.svc.cluster.local:${local.actions_cache_port}"

  # Budget for finalized cache entries; least recently used go first past it.
  # The volume is sized above it so eviction runs before the disk fills.
  actions_cache_max_bytes   = 40 * 1024 * 1024 * 1024
  actions_cache_volume_size = "50Gi"

  actions_cache_selector_labels = {
    "app.kubernetes.io/name"     = "github-actions-cache-server"
    "app.kubernetes.io/instance" = local.actions_cache_name
  }
}

# Self-hosted stand-in for GitHub's cache service: actions/cache, setup-*
# `cache:` and BuildKit type=gha all go here instead of to GitHub, because the
# runner image is patched to keep the ACTIONS_RESULTS_URL set in scale-set.tf.
# Anything else on that URL (artifacts) is forwarded to GitHub's results
# service, so while this is down, artifact steps fail as well as cache steps.
# See README.md.
resource "helm_release" "actions_cache" {
  name = local.actions_cache_name

  repository = "oci://ghcr.io/falcondev-oss/charts"
  chart      = "github-actions-cache-server"
  version    = "2.1.0"

  namespace = kubernetes_namespace_v1.github_org_runners.metadata[0].name

  timeout = 300

  values = [
    yamlencode({
      fullnameOverride = local.actions_cache_name

      config = {
        apiBaseUrl = local.actions_cache_url

        cacheMaxSizeBytes = local.actions_cache_max_bytes
        # GitHub's own cache drops entries unused for 7 days; capacity
        # eviction handles the rest.
        cacheCleanupOlderThanDays = 30

        # Payloads on the filesystem and metadata in SQLite, both on the one
        # volume: a single node, and nothing here is worth backing up.
        storage = {
          driver = "filesystem"
        }
        db = {
          driver = "sqlite"
        }
      }

      persistentVolumeClaim = {
        storage          = local.actions_cache_volume_size
        storageClassName = "openebs-zfs-localpv-general-no-backup"
      }

      # SQLite and the cache directory have one writer: never run two pods on
      # them, even for the few seconds a rolling update would overlap.
      strategy = {
        type = "Recreate"
      }

      # Provisional: no usage data yet. Idle Rust binary; CPU goes on hashing
      # and streaming archives during cache steps. Revisit against
      # docs/resource-sizing.md once it has run for a week.
      resources = {
        requests = {
          cpu    = "10m"
          memory = "32Mi"
        }
        limits = {
          cpu    = "2"
          memory = "512Mi"
        }
      }

      readinessProbe = {
        httpGet = {
          path = "/health"
          port = "cache"
        }
        initialDelaySeconds = 1
        periodSeconds       = 2
      }

      # The image has no shell, so the native sleep handler.
      lifecycle = {
        preStop = {
          sleep = {
            seconds = 5
          }
        }
      }

      # The server never calls the Kubernetes API.
      serviceAccount = {
        automount = false
      }

      # Merged with the chart's fsGroup and user settings.
      podSecurityContext = {
        fsGroupChangePolicy = "OnRootMismatch"
        seccompProfile = {
          type = "RuntimeDefault"
        }
      }

      securityContext = {
        allowPrivilegeEscalation = false
        readOnlyRootFilesystem   = true
      }

      # Scratch space for SQLite temp files, as the root filesystem is
      # read-only.
      extraVolumes = [
        {
          name     = "tmp"
          emptyDir = { sizeLimit = "1Gi" }
        },
      ]
      extraVolumeMounts = [
        {
          name      = "tmp"
          mountPath = "/tmp"
        },
      ]
    })
  ]
}

resource "kubernetes_manifest" "actions_cache_servicemonitor" {
  manifest = {
    apiVersion = "monitoring.coreos.com/v1"
    kind       = "ServiceMonitor"

    metadata = {
      name      = local.actions_cache_name
      namespace = kubernetes_namespace_v1.github_org_runners.metadata[0].name
    }

    spec = {
      selector = {
        matchLabels = local.actions_cache_selector_labels
      }

      endpoints = [
        {
          port = "cache"
          path = "/metrics"
        }
      ]
    }
  }

  depends_on = [helm_release.actions_cache]
}

module "actions_cache_dashboards" {
  source    = "../modules/grafana-dashboard"
  namespace = kubernetes_namespace_v1.github_org_runners.metadata[0].name

  dashboards = {
    actions-cache = templatefile("${path.module}/dashboards/actions-cache.json.tftpl", {
      max_bytes = local.actions_cache_max_bytes
    })
  }
}
