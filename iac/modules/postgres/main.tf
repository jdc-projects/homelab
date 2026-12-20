terraform {
  required_providers {
    kubernetes = {
      source = "hashicorp/kubernetes"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  database = coalesce(var.database, trimsuffix(var.name, "-db"))

  # Without an owner, the app gets a random username.
  do_generate_username = var.do_generate_credentials && var.owner == null
  owner                = local.do_generate_username ? random_password.username[0].result : coalesce(var.owner, local.database)

  default_parameters = {
    shared_buffers = "256MB"
  }
}

resource "random_password" "username" {
  count = local.do_generate_username ? 1 : 0

  length  = 16
  numeric = false
  special = false
  upper   = false

  # A changed default here must never rotate the credentials of a live database
  # (Postgres only reads them when it is first created).
  lifecycle {
    ignore_changes = all
  }
}

resource "random_password" "password" {
  count = var.do_generate_credentials ? 1 : 0

  length  = 32
  special = false

  # As above.
  lifecycle {
    ignore_changes = all
  }
}

resource "kubernetes_secret_v1" "credentials" {
  count = var.do_generate_credentials ? 1 : 0

  metadata {
    name      = var.credentials_secret_name
    namespace = var.namespace
  }

  data = merge(
    {
      username = local.owner
      password = random_password.password[0].result
    },
    var.extra_secret_data,
  )
}

resource "kubernetes_manifest" "cluster" {
  manifest = {
    apiVersion = "postgresql.cnpg.io/v1"
    kind       = "Cluster"

    metadata = {
      name      = var.name
      namespace = var.namespace

      # Only keeps this resource out of velero: Tofu recreates it after a
      # restore. Its volumes are still backed up.
      labels = {
        "velero.io/exclude-from-backup" = "true"
      }

      # To wake a cluster stuck in hibernation:
      # kubectl -n <namespace> annotate cluster <name> --overwrite cnpg.io/hibernation=off
      annotations = {
        "cnpg.io/hibernation" = var.is_hibernate ? "on" : "off"
      }
    }

    spec = {
      imageName = var.image

      instances = var.instances

      monitoring = {
        enablePodMonitor = true
      }

      postgresql = {
        parameters = merge(local.default_parameters, var.parameters)
      }

      bootstrap = {
        initdb = merge(
          {
            database = local.database
            owner    = local.owner
          },
          # Left out, CloudNativePG generates the credentials itself.
          { for key, name in { secret = one(kubernetes_secret_v1.credentials[*].metadata[0].name) } : key => { name = name } if var.do_generate_credentials },
        )
      }

      storage = {
        storageClass = var.storage_class_name
        size         = var.size

        pvcTemplate = {
          accessModes = ["ReadWriteOnce"]
        }
      }

      backup = {
        volumeSnapshot = {
          className = "openebs-zfs-localpv"
        }
      }

      resources = var.resources

      primaryUpdateStrategy = "unsupervised"
      primaryUpdateMethod   = "switchover"

      # Stop without waiting for apps to disconnect: their pools never do, so it
      # only added 3 minutes of refused connections. Clusters created before
      # CloudNativePG 1.31 still have its old default of 180.
      smartShutdownTimeout = 0

      logLevel = "info"
    }
  }

  field_manager {
    force_conflicts = true
  }

  # The nightly backup and the operator both change these.
  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
    "spec.postgresql.parameters",
    "spec.monitoring",
  ]

  wait {
    fields = merge(
      {
        "status.phase" = "Cluster in healthy state"
        # The version of the data. Without it, a major upgrade passes the other
        # checks before the operator has even started on it.
        "status.pgDataImageInfo.majorVersion" = regex(":(\\d+)[^/]*$", var.image)[0]
      },
      var.is_hibernate ? {
        "status.danglingPVC[${var.instances - 1}]" = "*"
        } : {
        "status.readyInstances"                   = var.instances
        "status.healthyPVC[${var.instances - 1}]" = "*"
      },
    )
  }

  lifecycle {
    prevent_destroy = true
  }
}
