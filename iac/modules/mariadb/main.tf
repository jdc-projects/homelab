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

# The MariaDB as it is now, if it exists.
data "kubernetes_resources" "existing" {
  api_version    = "k8s.mariadb.com/v1alpha1"
  kind           = "MariaDB"
  namespace      = var.namespace
  field_selector = "metadata.name=${var.name}"
}

locals {
  # bootstrapFrom only belongs in a MariaDB from its creation: added later, the
  # operator tries to initialise it again and reports it as failed. So an existing
  # one keeps what it has, and is_new only decides for one that doesn't exist.
  # (Unset fields come back as null all the way down, so check a leaf.)
  do_bootstrap = (
    length(data.kubernetes_resources.existing.objects) > 0
    ? try(data.kubernetes_resources.existing.objects[0].spec.bootstrapFrom.backupContentType, null) != null
    : !var.is_new
  )

  # Restores a newly created MariaDB from the latest nightly backup on the volume.
  bootstrap_from = { for key, value in {
    bootstrapFrom = {
      backupContentType = "Physical"

      volume = {
        persistentVolumeClaim = {
          claimName = kubernetes_persistent_volume_claim_v1.backup.metadata[0].name
        }
      }
    }
  } : key => value if local.do_bootstrap }
}

# Left on, a rebuild after a disaster would give an empty database.
check "is_new" {
  assert {
    condition     = !var.is_new
    error_message = "${var.name} won't be restored from its backups if it is ever recreated. Now that it exists, remove is_new and apply."
  }
}

resource "random_password" "root_password" {
  length  = 50
  special = false

  # A changed default here must never rotate the credentials of a live database.
  lifecycle {
    ignore_changes = all
  }
}

resource "kubernetes_secret_v1" "root_password" {
  metadata {
    name      = var.root_password_secret_name
    namespace = var.namespace
  }

  data = {
    password = random_password.root_password.result
  }
}

resource "random_password" "metrics_password" {
  length  = 50
  special = false

  # As above.
  lifecycle {
    ignore_changes = all
  }
}

resource "kubernetes_secret_v1" "metrics_password" {
  metadata {
    name      = var.metrics_password_secret_name
    namespace = var.namespace
  }

  data = {
    password = random_password.metrics_password.result
  }
}

# How a new or broken replica is copied from a healthy one.
resource "kubernetes_manifest" "recovery_template" {
  manifest = {
    apiVersion = "k8s.mariadb.com/v1alpha1"
    kind       = "PhysicalBackup"

    metadata = {
      name      = "${var.name}-recovery-template"
      namespace = var.namespace
    }

    spec = {
      mariaDbRef = {
        name      = var.name
        waitForIt = false
      }

      schedule = {
        suspend = true
      }

      target = "PreferReplica"

      storage = {
        volumeSnapshot = {
          volumeSnapshotClassName = "openebs-zfs-localpv"
        }
      }
    }
  }
}

resource "kubernetes_manifest" "mariadb" {
  manifest = {
    apiVersion = "k8s.mariadb.com/v1alpha1"
    kind       = "MariaDB"

    metadata = {
      name      = var.name
      namespace = var.namespace

      labels = local.velero_exclude
    }

    spec = merge(local.bootstrap_from, {
      image = var.image

      # Keeps the StatefulSet, Pods and the rest the operator creates out of velero.
      inheritMetadata = {
        labels = local.velero_exclude
      }

      replicas = var.replicas

      rootPasswordSecretKeyRef = {
        name = kubernetes_secret_v1.root_password.metadata[0].name
        key  = "password"
      }

      # Complete on purpose: given a template without the size or class, the
      # operator replaces it with its own and drops the label, so data volumes
      # made later would be backed up.
      storage = {
        size             = var.size
        storageClassName = var.storage_class_name

        volumeClaimTemplate = {
          accessModes      = ["ReadWriteOnce"]
          storageClassName = var.storage_class_name

          resources = {
            requests = {
              storage = var.size
            }
          }

          metadata = {
            labels = local.velero_exclude
          }
        }
      }

      resources = var.resources

      replication = {
        enabled = true

        agent = {
          image = var.operator_image

          resources = {
            requests = { cpu = "10m", memory = "32Mi" }
            limits   = { cpu = "2", memory = "128Mi" }
          }
        }

        # The API refuses to create a MariaDB that sets anything here but not the
        # image.
        initContainer = {
          image = var.operator_image

          resources = {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "200m", memory = "128Mi" }
          }
        }

        replica = {
          bootstrapFrom = {
            physicalBackupTemplateRef = {
              name = kubernetes_manifest.recovery_template.manifest.metadata.name
            }
          }

          recovery = {
            enabled                = true
            errorDurationThreshold = "5m"
          }
        }
      }

      # Spell the block out as the API defaults it, so the exporter image can be
      # pinned: with `spec.metrics` listed as a computed field the provider
      # treated the whole block as server-owned and never applied changes to
      # it. mariadb-operator (26.6.0 and 26.10.2 alike) still defaults to
      # prom/mysqld-exporter v0.15.1, which carries CVE-2025-68121 and
      # CVE-2024-24790; v0.21.0 has neither and still accepts the
      # --config.my-cnf flag the operator passes.
      metrics = {
        enabled = true

        exporter = {
          image = "prom/mysqld-exporter:v0.21.0"
          port  = 9104

          resources = {
            requests = { cpu = "10m", memory = "16Mi" }
            limits   = { cpu = "1250m", memory = "128Mi" }
          }
        }

        username = "${var.name}-metrics"

        passwordSecretKeyRef = {
          name     = kubernetes_secret_v1.metrics_password.metadata[0].name
          key      = "password"
          generate = false
        }
      }

      suspend = false
    })
  }

  computed_fields = [
    "metadata.labels",
    "metadata.annotations",
    "spec.suspend",
  ]

  field_manager {
    force_conflicts = true
  }

  lifecycle {
    prevent_destroy = true
  }

  wait {
    condition {
      type   = "Ready"
      status = "True"
    }
  }
}
