resource "helm_release" "grafana_operator" {
  name      = "grafana-operator"
  namespace = kubernetes_namespace_v1.grafana_operator.metadata[0].name

  repository = "oci://ghcr.io/grafana/helm-charts"
  chart      = "grafana-operator"
  version    = "5.26.0"

  set = [
    {
      name  = "crds.immutable"
      value = "false"
    },
    {
      name  = "serviceMonitor.enabled"
      value = "true"
    },
  ]

  timeout = 300

  # Requests ~ 7-day p95, limits ~ 1.5x the 30-day peak.
  values = [
    yamlencode({
      resources = {
        requests = { cpu = "25m", memory = "64Mi" }
        limits   = { cpu = "250m", memory = "128Mi" }
      }
    }),
  ]
}
