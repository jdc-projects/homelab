locals {
  chart_repository = "oci://ghcr.io/mariadb-operator/charts"
  # Bump operator_image in iac/modules/mariadb with it.
  chart_version = "26.6.0"
}

resource "helm_release" "mariadb_operator_crds" {
  name      = "mariadb-operator-crds"
  namespace = kubernetes_namespace_v1.mariadb_operator.metadata[0].name

  repository = local.chart_repository
  chart      = "mariadb-operator-crds"
  version    = local.chart_version

  timeout = 300
}

resource "helm_release" "mariadb_operator" {
  name      = "mariadb-operator"
  namespace = kubernetes_namespace_v1.mariadb_operator.metadata[0].name

  repository = local.chart_repository
  chart      = "mariadb-operator"
  version    = local.chart_version

  timeout = 300

  set = [
    {
      name  = "metrics.enabled"
      value = "true"
    },
  ]

  depends_on = [helm_release.mariadb_operator_crds]

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      resources = {
        requests = { cpu = "15m", memory = "192Mi" }
        limits   = { cpu = "750m", memory = "512Mi" }
      }
      certController = {
        resources = {
          requests = { cpu = "10m", memory = "96Mi" }
          limits   = { cpu = "200m", memory = "256Mi" }
        }
      }
      webhook = {
        resources = {
          requests = { cpu = "10m", memory = "48Mi" }
          limits   = { cpu = "200m", memory = "128Mi" }
        }
      }
    }),
  ]
}
