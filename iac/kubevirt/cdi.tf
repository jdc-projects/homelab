resource "kubernetes_manifest" "cdi_instance" {
  manifest = {
    apiVersion = "cdi.kubevirt.io/v1beta1"
    kind       = "CDI"

    metadata = {
      name = "cdi"
    }

    spec = {
      config = {
        featureGates = [
          "HonorWaitForFirstConsumer",
        ]
        scratchSpaceStorageClass = "openebs-zfs-localpv-bulk-no-backup"
      }
      # Component resources, from observed usage: requests ~ 7-day p95,
      # limits ~ 1.5x the 30-day peak. Patches are applied by the operator.
      # Keep this order: the operator rewrites the list into it, and any other
      # order is a permanent diff that then fails to apply (field conflict).
      customizeComponents = {
        patches = [
          {
            resourceType = "Deployment"
            resourceName = "cdi-apiserver"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "cdi-apiserver", resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "1250m", memory = "128Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "cdi-uploadproxy"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "cdi-uploadproxy", resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "200m", memory = "128Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "cdi-deployment"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "cdi-deployment", resources = { requests = { cpu = "50m", memory = "192Mi" }, limits = { cpu = "1500m", memory = "384Mi" } } }] } } } })
          },
        ]
      }
      imagePullPolicy = "IfNotPresent"
      infra = {
        nodeSelector = {
          "kubernetes.io/os" = "linux"
        }
        tolerations = [
          {
            key      = "CriticalAddonsOnly"
            operator = "Exists"
          },
        ]
      }
      workload = {
        nodeSelector = {
          "kubernetes.io/os" = "linux"
        }
      }
    }
  }

  wait {
    condition {
      type   = "Available"
      status = "True"
    }

    condition {
      type   = "Progressing"
      status = "False"
    }

    condition {
      type   = "Degraded"
      status = "False"
    }
  }
}

resource "kubernetes_service_v1" "cdi_uploadproxy_nodeport" {
  metadata {
    name      = "cdi-uploadproxy-nodeport"
    namespace = "cdi"

    labels = {
      "cdi.kubevirt.io" = "cdi-uploadproxy"
    }
  }

  spec {
    type = "NodePort"

    selector = {
      "cdi.kubevirt.io" = "cdi-uploadproxy"
    }

    port {
      port        = 443
      target_port = 8443
      node_port   = 31001
      protocol    = "TCP"
    }
  }
}

# The StorageProfile spec for the openebs zfs classes (clone strategy and
# access modes) is declared in openebs/storage-profiles.tf.
