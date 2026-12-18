resource "helm_release" "openebs" {
  name = "openebs"

  repository = "https://openebs.github.io/openebs"
  chart      = "openebs"
  version    = "4.6.2"

  namespace = kubernetes_namespace.openebs.metadata[0].name

  timeout = 300

  set = [
    {
      name  = "zfs-localpv.enabled"
      value = "true"
    },
    {
      name  = "lvm-localpv.enabled"
      value = "false"
    },
    {
      name  = "mayastor.enabled"
      value = "false"
    },
    {
      name  = "engines.local.lvm.enabled"
      value = "false"
    },
    {
      name  = "engines.replicated.mayastor.enabled"
      value = "false"
    },
    {
      name  = "loki.enabled"
      value = "false"
    },
    {
      name  = "alloy.enabled"
      value = "false"
    },
    # Disable the hostpath localpv storage engine - nothing uses it, all
    # storage goes through zfs-localpv. Prevents the chart from creating
    # the openebs-hostpath storage class and localpv-provisioner deployment.
    {
      name  = "engines.local.hostpath.enabled"
      value = "false"
    },
  ]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      "zfs-localpv" = {
        # zfs-localpv applies one resources block to every container in a pod,
        # so requests here are the pod total split across its containers
        # (node: 2 containers, controller: 5).
        zfsNode = {
          resources = {
            requests = { cpu = "100m", memory = "96Mi" }
            limits   = { cpu = "1500m", memory = "1Gi" }
          }
        }
        zfsController = {
          resources = {
            requests = { cpu = "10m", memory = "64Mi" }
            limits   = { cpu = "200m", memory = "192Mi" }
          }
        }
      }
    }),
  ]
}
