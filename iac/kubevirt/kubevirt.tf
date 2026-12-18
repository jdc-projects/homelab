resource "kubernetes_manifest" "kubevirt_instance" {
  manifest = {
    apiVersion = "kubevirt.io/v1"
    kind       = "KubeVirt"

    metadata = {
      name      = "kubevirt"
      namespace = data.kubernetes_namespace.kubevirt.metadata[0].name
    }

    spec = {
      certificateRotateStrategy = {}
      configuration = {
        developerConfiguration = {
          featureGates = [
            "HostDevices",
            "ExpandDisks",
          ]
        }

        permittedHostDevices = {
          pciHostDevices = [
            {
              pciVendorSelector = "${var.opnsense_nic_vendor_id}:${var.opnsense_nic_product_id}"
              resourceName      = "${var.server_base_domain}/opnsense_nic"
            },
          ]
        }

        supportContainerResources = [
          {
            type = "guest-console-log"
            resources = {
              requests = {
                cpu    = "100m"
                memory = "60M"
              }
              limits = {
                cpu    = "100m"
                memory = "60M"
              }
            }
          },
        ]
      }
      # Component resources, from observed usage: requests ~ 7-day p95,
      # limits ~ 1.5x the 30-day peak. Patches are applied by the operator.
      customizeComponents = {
        patches = [
          {
            resourceType = "Deployment"
            resourceName = "virt-api"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "virt-api", resources = { requests = { cpu = "15m", memory = "384Mi" }, limits = { cpu = "200m", memory = "768Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "virt-controller"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "virt-controller", resources = { requests = { cpu = "20m", memory = "384Mi" }, limits = { cpu = "750m", memory = "768Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "virt-exportproxy"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "exportproxy", resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "200m", memory = "128Mi" } } }] } } } })
          },
          {
            resourceType = "DaemonSet"
            resourceName = "virt-handler"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "virt-handler", resources = { requests = { cpu = "10m", memory = "256Mi" }, limits = { cpu = "200m", memory = "384Mi" } } }] } } } })
          },
          {
            resourceType = "DaemonSet"
            resourceName = "virt-handler"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { initContainers = [{ name = "virt-launcher", resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "500m", memory = "256Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "virt-template-apiserver"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "apiserver", resources = { requests = { cpu = "10m", memory = "48Mi" }, limits = { cpu = "200m", memory = "128Mi" } } }] } } } })
          },
          {
            resourceType = "Deployment"
            resourceName = "virt-template-controller"
            type         = "strategic"
            patch        = jsonencode({ spec = { template = { spec = { containers = [{ name = "manager", resources = { requests = { cpu = "10m", memory = "32Mi" }, limits = { cpu = "200m", memory = "128Mi" } } }] } } } })
          },
        ]
      }
      imagePullPolicy        = "IfNotPresent"
      workloadUpdateStrategy = {}
    }
  }
}

resource "null_resource" "kubevirt_readiness_check" {
  provisioner "local-exec" {
    command = <<-EOF
      kubectl -n ${kubernetes_manifest.kubevirt_instance.manifest.metadata.namespace} wait kubevirt ${kubernetes_manifest.kubevirt_instance.manifest.metadata.name} --timeout 5m --for condition=Available
    EOF
  }

  lifecycle {
    replace_triggered_by = [
      kubernetes_manifest.kubevirt_instance
    ]
  }
}
