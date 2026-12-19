terraform {
  required_providers {
    helm = {
      source = "hashicorp/helm"
    }
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
  }
}

locals {
  # Data outlives a restart, so an OOM kill would reload the same data and loop:
  # stop at 75% of the memory limit and evict instead. With noeviction there is
  # nothing to evict, so no cap: it would only make writes fail sooner.
  maxmemory_mb = floor(tonumber(trimsuffix(var.resources.limits.memory, "Mi")) * 0.75)

  config = concat(
    # Snapshot within 60s of a change (the default can wait an hour); a clean
    # shutdown always saves.
    ["save 60 1"],
    var.maxmemory_policy == "noeviction" ? [] : ["maxmemory ${local.maxmemory_mb}mb"],
    ["maxmemory-policy ${var.maxmemory_policy}"],
  )
}

# Separate from the chart, so removing the release can't delete it.
resource "kubernetes_persistent_volume_claim_v1" "valkey_data" {
  metadata {
    name      = "${var.name}-data"
    namespace = var.namespace
  }

  spec {
    access_modes = ["ReadWriteOnce"]

    resources {
      requests = {
        storage = var.size
      }
    }

    storage_class_name = var.storage_class_name
  }
}

resource "helm_release" "valkey" {
  name      = var.name
  namespace = var.namespace

  repository = "https://valkey.io/valkey-helm/"
  chart      = "valkey"
  version    = var.chart_version

  timeout = 300

  postrender = {
    binary_path = "${path.module}/postrender.sh"
    # Ignored by the script: without the hash an edit to it would never be
    # rolled out.
    args = [filesha256("${path.module}/postrender.sh")]
  }

  values = [
    yamlencode({
      resources = var.resources

      initResources = {
        requests = { cpu = "10m", memory = "32Mi" }
        limits   = { cpu = "500m", memory = "256Mi" }
      }

      metrics = {
        enabled = true

        serviceMonitor = {
          enabled = true
        }

        exporter = {
          resources = var.metrics_resources
        }
      }

      # The chart uses Recreate, as a single writer on one volume needs, so every
      # second before ready is downtime: poll fast while starting (the chart
      # default is every 10s).
      startupProbe = {
        periodSeconds    = 1
        failureThreshold = 60
      }

      readinessProbe = {
        periodSeconds = 5
      }

      persistence = {
        enabled       = true
        existingClaim = kubernetes_persistent_volume_claim_v1.valkey_data.metadata[0].name
      }

      extraConfig = "${join("\n", local.config)}\n"
    }),
  ]
}
