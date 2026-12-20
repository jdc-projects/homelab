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
  # Data outlives a restart, so an OOM kill would reload the same data and loop.
  # Stop at 75% of the memory limit instead, and evict or (with noeviction)
  # refuse writes. The rest is headroom for saving to disk.
  maxmemory_mb = floor(tonumber(trimsuffix(var.resources.limits.memory, "Mi")) * 0.75)

  config = concat(
    # Snapshot within 60s of a change (the default can wait an hour); a clean
    # shutdown always saves.
    ["save 60 1"],
    # Log every write too, so a crash loses about a second rather than a minute.
    var.do_enable_aof ? ["appendonly yes", "appendfsync everysec"] : [],
    ["maxmemory ${local.maxmemory_mb}mb"],
    ["maxmemory-policy ${var.maxmemory_policy}"],
  )

  # registry/repository:tag[@digest], which the chart takes as three values.
  image = var.image == null ? null : regex("^(?P<registry>[^/]+)/(?P<repository>[^:@]+):(?P<tag>.+)$", var.image)

  password_key = "password"
}

resource "random_password" "password" {
  count = var.do_enable_auth ? 1 : 0

  length  = 32
  special = false

  # A changed default here must never rotate a live password.
  lifecycle {
    ignore_changes = all
  }
}

resource "kubernetes_secret_v1" "credentials" {
  count = var.do_enable_auth ? 1 : 0

  metadata {
    name      = "${var.name}-credentials"
    namespace = var.namespace
  }

  data = {
    (local.password_key) = random_password.password[0].result
  }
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

  values = compact([
    yamlencode({
      # Keeps the Service's name the same as the release's, whatever it is.
      fullnameOverride = var.name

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
    local.image == null ? "" : yamlencode({ image = local.image }),
    !var.do_enable_auth ? "" : yamlencode({
      auth = {
        enabled             = true
        usersExistingSecret = kubernetes_secret_v1.credentials[0].metadata[0].name

        aclUsers = {
          default = {
            permissions = "~* &* +@all"
            passwordKey = local.password_key
          }
        }
      }

      # The chart doesn't restart the pod when a secret it didn't make changes.
      podAnnotations = {
        "checksum/credentials" = nonsensitive(sha256(random_password.password[0].result))
      }
    }),
  ])
}
